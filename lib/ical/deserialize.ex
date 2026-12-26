defmodule ICal.Deserialize.Macros do
  @moduledoc false

  defmacro append(a, b) do
    quote do
      <<unquote(a)::binary, unquote(b)::utf8>>
    end
  end
end

defmodule ICal.Deserialize do
  @moduledoc false
  # this module contains a small library of functions shared between
  # different modules that do parsing
  import __MODULE__.Macros

  def attachment(data) do
    {data, params} = params(data)
    {data, value} = value(data)

    attachment =
      case params do
        %{"ENCODING" => "BASE64", "VALUE" => "BINARY"} ->
          %ICal.Attachment{data_type: :base64, data: value}

        %{"ENCODING" => "8BIT", "VALUE" => "BINARY"} ->
          %ICal.Attachment{data_type: :base8, data: value}

        _params ->
          case value do
            <<"CID:", cid::binary>> -> %ICal.Attachment{data_type: :cid, data: cid}
            value -> %ICal.Attachment{data_type: :uri, data: value}
          end
      end
      |> Map.put(:mimetype, Map.get(params, "FMTTYPE"))

    {data, attachment}
  end

  def gather_unrecognized_component(<<>> = data, _end_tag, acc), do: {data, acc}

  def gather_unrecognized_component(data, end_tag, acc) do
    if String.starts_with?(data, end_tag) do
      length = byte_size(end_tag)
      <<_::binary-size(^length), rest::binary>> = data
      {rest, acc ++ [end_tag]}
    else
      {data, key} = rest_of_key(data, "")
      {data, params} = params(data)
      {data, value} = value(data)
      gather_unrecognized_component(data, end_tag, acc ++ [{key, params, value}])
    end
  end

  # called when an X- property is encountered. parses the remainder of the propertyproperty
  def parse_custom_property(data) do
    {data, key} = ICal.Deserialize.rest_of_key(data, "X-")
    {data, params} = ICal.Deserialize.params(data)
    {data, value} = ICal.Deserialize.value(data)
    {data, key, %{params: params, value: value}}
  end

  def parse_custom_property(data, component) do
    {data, key, custom_entry} = parse_custom_property(data)
    custom_properties = Map.put(component.custom_properties, key, custom_entry)
    {data, %{component | custom_properties: custom_properties}}
  end

  # this fetch the rest of a key, e.g. from some part near the start
  # of a line to the first ; (signalling params) or : (signaling value)
  def rest_of_key(<<?\r, ?\n, data::binary>>, key), do: {data, key}
  def rest_of_key(<<?\n, data::binary>>, key), do: {data, key}
  def rest_of_key(<<?;, _::binary>> = data, key), do: {data, key}

  def rest_of_key(<<?:, _::binary>> = data, key), do: {data, key}

  def rest_of_key(<<c::utf8, data::binary>>, key) do
    rest_of_key(data, <<key::binary, c::utf8>>)
  end

  # this parses out a comma separated list. they can have \-escaped
  # entries, escaped newlines, ... it should also skip over malformations
  # such as empty entries
  def comma_separated_list(data) do
    comma_separated_list(data, [])
  end

  defp comma_separated_list(data, acc) do
    case comma_separated_list_entry(data, "") do
      {:more, data, value} -> comma_separated_list(data, accumulate_if_not_empty(acc, value))
      {data, value} -> {data, accumulate_if_not_empty(acc, value)}
    end
  end

  defp comma_separated_list_entry(<<>> = data, value), do: {data, value}

  defp comma_separated_list_entry(<<?\n, data::binary>>, value) do
    continue_on_line_fold(data, value, &comma_separated_list_entry/2)
  end

  defp comma_separated_list_entry(<<?\r, ?\n, data::binary>>, value) do
    continue_on_line_fold(data, value, &comma_separated_list_entry/2)
  end

  defp comma_separated_list_entry(<<?\\, ?n, data::binary>>, value) do
    comma_separated_list_entry(data, append(value, ?\n))
  end

  defp comma_separated_list_entry(<<?\\, c::utf8, data::binary>>, value) do
    comma_separated_list_entry(data, append(value, c))
  end

  defp comma_separated_list_entry(<<?,, data::binary>>, value) do
    {:more, data, value}
  end

  defp comma_separated_list_entry(<<c::utf8, data::binary>>, value) do
    comma_separated_list_entry(data, append(value, c))
  end

  defp accumulate_if_not_empty(acc, ""), do: acc
  defp accumulate_if_not_empty(acc, value), do: acc ++ List.wrap(value)

  def value(data) do
    case value(data, <<>>) do
      {data, <<>>} -> {data, nil}
      value -> value
    end
  end

  defp value(data, acc) do
    {data, acc} = rest_of_line(data, acc)
    continue_on_line_fold(data, acc, &value/2)
  end

  # end of data
  defp rest_of_line(<<>> = data, acc), do: {data, acc}

  # a literal \n, so turn it into a newline, per the spec
  defp rest_of_line(<<?\\, ?n, data::binary>>, acc) do
    rest_of_line(data, append(acc, ?\n))
  end

  # escaped character!
  defp rest_of_line(<<?\\, c::utf8, data::binary>>, acc) do
    rest_of_line(data, append(acc, c))
  end

  # both kinds of new lines signal we are done
  defp rest_of_line(<<?\n, data::binary>>, acc), do: {data, acc}
  defp rest_of_line(<<?\r, ?\n, data::binary>>, acc), do: {data, acc}

  # not done yet, take a character and keep moving
  defp rest_of_line(<<c::utf8, data::binary>>, acc) do
    rest_of_line(data, append(acc, c))
  end

  # Skipping params allows motoring through the parameters section without
  # complex parsing or allocation of data. e.g. this is an optimization.
  def skip_params(<<>> = data), do: data

  def skip_params(<<?\n, _::binary>> = data) do
    continue_on_line_fold(data, :no_value, &skip_params/1)
  end

  def skip_params(<<?\r, ?\n, _::binary>> = data) do
    continue_on_line_fold(data, :no_value, &skip_params/1)
  end

  def skip_params(<<?", data::binary>>), do: skip_param_quoted_section(data)

  # escaped characters!
  def skip_params(<<?\\, _::utf8, data::binary>>) do
    skip_params(data)
  end

  # the : means we have reach the value. note that an escape colon is caught
  # in the previous function header
  def skip_params(<<?:, data::binary>>), do: data

  def skip_params(<<_::utf8, data::binary>>) do
    skip_params(data)
  end

  defp skip_param_quoted_section(<<>> = data), do: data

  defp skip_param_quoted_section(<<?\n, data::binary>>) do
    continue_on_line_fold(data, :no_value, &skip_param_quoted_section/1)
  end

  defp skip_param_quoted_section(<<?\\, _::utf8, data::binary>>) do
    skip_param_quoted_section(data)
  end

  defp skip_param_quoted_section(<<?", data::binary>>), do: skip_params(data)

  defp skip_param_quoted_section(<<_::utf8, data::binary>>) do
    skip_param_quoted_section(data)
  end

  # used to get parameter-list formatted *values*
  # this is where the value of an entry is formated the same way
  # a paramter list is. e.g. RRULE, aka recurrence rules
  # this can't use the regular params/1 function since that
  # insists on starting with a ';' as per the spec
  def param_list(data), do: params(data, <<>>, %{})

  # used to get parameters applied to keys, e.g. KEY;PARAMS=VALUE...:VALUE
  # these are tricky as they can be quoted, have escapes, and more
  # if we start with a ';' just skip it
  def params(<<?;, data::binary>>), do: params(data, <<>>, %{})
  # if we start with a ':', we hav eno params
  def params(<<?:, data::binary>>), do: {data, %{}}
  # we have no params, but also no value .. return anyways!
  def params(data), do: {data, %{}}

  # called on multi-line continuation via continue_on_line_fold
  defp params(data, {val, params}), do: params(data, val, params)

  # parse the actual list of params, first checking for end of buffer or line
  defp params(<<>> = data, _val, params), do: {data, params}

  defp params(<<?\n, data::binary>>, val, params) do
    continue_on_line_fold(data, {val, params}, &params/2)
  end

  defp params(<<?\r, ?\n, data::binary>>, val, params) do
    continue_on_line_fold(data, {val, params}, &params/2)
  end

  # escaped character!
  defp params(<<?\\, c::utf8, data::binary>>, val, params) do
    params(data, append(val, c), params)
  end

  # a ';' means this parameter is complete, and a new one should begin
  # paramters with no values get an empty string for consistency
  defp params(<<?;, data::binary>>, val, params) do
    params(data, <<>>, Map.put(params, val, ""))
  end

  # a ":" means we've hit a value entry and are done, similar to new lines.
  defp params(<<?:, data::binary>>, val, params), do: {data, Map.put(params, val, "")}

  # the '=' means we have the key for the entry, and now need to look for value
  # in this case the value is between "s, so parse a *quoted* value
  defp params(<<?=, ?", data::binary>>, key, params) do
    quoted_param(data, key, params)
  end

  # in this case, it's just a normal value, so start parsing that without looking for "s
  defp params(<<?=, data::binary>>, key, params) do
    {data, value} = param_value(data, <<>>)

    case value do
      {:next_param, value} ->
        params(data, <<>>, Map.put(params, key, decode_param(value)))

      value ->
        {data, Map.put(params, key, decode_param(value))}
    end
  end

  # more data, add it to the accumulator and keep moving
  defp params(<<c::utf8, data::binary>>, val, params), do: params(data, append(val, c), params)

  # a param value goes to the end of the data, the line, or until an unescaped `:` character.
  # an unescaped `;` also stops the value, but signals that another parameter is next
  defp param_value(<<>> = data, val), do: {data, val}

  # check for end-of-lines
  defp param_value(<<?\n, data::binary>>, val) do
    continue_on_line_fold(data, val, &param_value/2)
  end

  defp param_value(<<?\r, ?\n, data::binary>>, val) do
    continue_on_line_fold(data, val, &param_value/2)
  end

  # convert literal "\n" into a new line
  defp param_value(<<?\\, ?n, data::binary>>, val) do
    param_value(data, append(val, ?\n))
  end

  # escape characters...
  defp param_value(<<?\\, c::utf8, data::binary>>, val) do
    param_value(data, append(val, c))
  end

  # we've hit a value entry, stop here
  defp param_value(<<?:, data::binary>>, val), do: {data, val}

  # another param starts, so recurse to params again
  defp param_value(<<?;, data::binary>>, val) do
    {data, {:next_param, val}}
  end

  # just more data, keep going
  defp param_value(<<c::utf8, data::binary>>, val) do
    param_value(data, append(val, c))
  end

  # quote params can also be lists, so this function allows
  # recursion within lists.
  defp quoted_param(data, key, params) do
    {data, value} = param_value_quoted(data, <<>>)

    case value do
      {:next_list_value, value} ->
        quoted_param(data, key, add_quoted_value_to_params(params, key, value, []))

      {:next_param, value} ->
        params(data, <<>>, add_quoted_value_to_params(params, key, value, nil))

      value ->
        {data, add_quoted_value_to_params(params, key, value, nil)}
    end
  end

  # a quoted param value is the same as a param value, with the added complication
  # that it is quoted, so it does not really end until a matching unquoted `"`.
  # if a `;` is encountered, there is another parameter that follows
  defp param_value_quoted(<<>> = data, val) do
    {data, val}
  end

  defp param_value_quoted(<<?\n, data::binary>>, val) do
    {data, val}
  end

  defp param_value_quoted(<<?\r, ?\n, data::binary>>, val) do
    {data, val}
  end

  defp param_value_quoted(<<?\\, ?n, data::binary>>, val) do
    param_value_quoted(data, append(val, ?\n))
  end

  defp param_value_quoted(<<?\\, c::utf8, data::binary>>, val) do
    param_value_quoted(data, append(val, c))
  end

  # this is not only a quoted parameter, but a LIST of quoted parameters
  defp param_value_quoted(<<?", ?,, ?", data::binary>>, val) do
    {data, {:next_list_value, val}}
  end

  # done!
  defp param_value_quoted(<<?", ?:, data::binary>>, val) do
    {data, val}
  end

  # another param detect, so recurse to params again
  defp param_value_quoted(<<?", ?;, data::binary>>, val) do
    {data, {:next_param, val}}
  end

  defp param_value_quoted(<<c::utf8, data::binary>>, val) do
    param_value_quoted(data, append(val, c))
  end

  # RFC 6868: `^^`, `^'` and `^n` in a parameter value stand for `^`, `"` and a line break; any other `^` is kept. Run on the whole value, after it is unfolded, as a fold may fall inside a sequence. Most values have no `^`, and are returned as they are.
  defp decode_param(value) do
    case :binary.match(value, "^") do
      :nomatch -> value
      _ -> decode_param(value, <<>>)
    end
  end

  defp decode_param(<<>>, acc), do: acc
  defp decode_param(<<"^^", rest::binary>>, acc), do: decode_param(rest, <<acc::binary, ?^>>)
  defp decode_param(<<"^'", rest::binary>>, acc), do: decode_param(rest, <<acc::binary, ?">>)
  defp decode_param(<<"^n", rest::binary>>, acc), do: decode_param(rest, <<acc::binary, ?\n>>)

  defp decode_param(<<byte, rest::binary>>, acc),
    do: decode_param(rest, <<acc::binary, byte>>)

  # since it may be a quoted *list*, check to see if there is a list started
  # and if so add the value to the key
  defp add_quoted_value_to_params(params, key, val, default) do
    val = decode_param(val)

    case Map.get(params, key, default) do
      acc when is_list(acc) ->
        Map.put(params, key, acc ++ [val])

      _current ->
        Map.put(params, key, val)
    end
  end

  # just completely skip the line, don't even both collecting the data
  @spec skip_line(binary()) :: binary()
  def skip_line(<<>> = data), do: data
  def skip_line(<<?\n, data::binary>>), do: continue_on_line_fold(data, :no_value, &skip_line/1)
  def skip_line(<<_::utf8, data::binary>>), do: skip_line(data)

  # continue_on_line_fold checks to see if the first character is a tab or a space
  # and if so, continues the parsing by calling the continuation `fun`
  # with the state, otherwise it simply returns the state.
  #
  # The state is `{data, value}` unless `:no_value` is passed in as the value,
  # in which case the state is just `data`. This allows sharing this code between
  # functions which are simply skipping bytes and not accumulating them, and
  # functions which are accumulating values to be returned.
  @spec continue_on_line_fold(data :: binary, :no_value | term, function) ::
          {data :: binary, value :: term} | (data :: binary)
  defp continue_on_line_fold(<<?\t, data::binary>>, value, fun) do
    continue_line(data, value, fun)
  end

  defp continue_on_line_fold(<<?\s, data::binary>>, value, fun) do
    continue_line(data, value, fun)
  end

  defp continue_on_line_fold(data, :no_value, _fun), do: data
  defp continue_on_line_fold(data, {_accumulator, value}, _fun), do: {data, value}
  defp continue_on_line_fold(data, value, _fun), do: {data, value}

  defp continue_line(data, :no_value, fun), do: fun.(data)
  defp continue_line(data, value, fun), do: fun.(data, value)

  # this parses a GEO entry, which is a ;-separated tuple of lat/lon
  def parse_geo(data) do
    with [lat, lon] <- String.split(data, ";", parts: 2),
         {lat_f, ""} when lat_f >= -90 and lat_f <= 90 <- Float.parse(lat),
         {lon_f, ""} when lon_f >= -180 and lon_f <= 180 <- Float.parse(lon) do
      {lat_f, lon_f}
    else
      _ -> nil
    end
  end

  # convert a string to a proper timezone, this includes ones with a /
  # but also ones like Central Standard Time, so we try our best to normalize those
  # all else fails, use the calendar default timezone if one was declared
  def to_timezone(timezone, default \\ "Etc/UTC")
  def to_timezone(nil, default), do: default

  def to_timezone(timezone, default) do
    cond do
      String.contains?(timezone, "/") ->
        timezone

      ICal.Deserialize.Timezone.windows_to_olson(timezone) != nil ->
        ICal.Deserialize.Timezone.windows_to_olson(timezone)

      true ->
        default
    end
  end

  @doc """
  Parses a simple ICal date string to a `Date.t()`.
  """
  @spec to_date(String.t() | nil) :: Date.t()
  def to_date(date_string) do
    # of the form {YYYY}{MM}{DD}
    with <<y::binary-size(4), m::binary-size(2), d::binary-size(2)>> <- date_string,
         {year, ""} <- Integer.parse(y),
         {month, ""} <- Integer.parse(m),
         {day, ""} <- Integer.parse(d),
         {:ok, date} <- Date.new(year, month, day) do
      date
    else
      _ -> nil
    end
  end

  @doc """
  Parses iCal datetime strings into date/times.

  It respects TZID and VALUE parameters for properties, which can control the type and
  location of the resulting date/time.

  It returns `nil` for ill-formed dates or datetime strings.
  """
  @spec to_date(String.t() | nil, map, ICal.t()) ::
          ICal.optional_rfc5455_date()
  def to_date(nil, _params, _calendar), do: nil

  def to_date(date_string, %{"VALUE" => "DATE"}, _calendar) do
    to_date(date_string)
  end

  def to_date(date_string, %{"TZID" => timezone}, %ICal{default_timezone: default_timezone}) do
    to_date_in_timezone(date_string, timezone, default_timezone)
  end

  def to_date(date_string, _params, %ICal{default_timezone: default_timezone}) do
    to_date_in_timezone(date_string, nil, default_timezone)
  end

  def to_date_in_timezone(date_string, timezone) do
    to_date_in_timezone(date_string, timezone, nil)
  end

  defp to_date_in_timezone(date_string, target_tz, fallback_tz) do
    # datetime in the form "{YYYY}{0M}{0D}T{h24}{m}{s}[Z]"
    with <<y::binary-size(4), m::binary-size(2), d::binary-size(2), ?T, t_h::binary-size(2),
           t_m::binary-size(2), t_s::binary-size(2), rest::binary>>
         when rest == "" or rest == "Z" <- date_string,
         {year, ""} <- Integer.parse(y),
         {month, ""} <- Integer.parse(m),
         {day, ""} <- Integer.parse(d),
         {hour, ""} <- Integer.parse(t_h),
         {minute, ""} <- Integer.parse(t_m),
         {second, ""} <- Integer.parse(t_s) do
      to_date_in_timezone(year, month, day, hour, minute, second, rest, target_tz, fallback_tz)
    else
      _ -> nil
    end
  end

  # when the TS is in UTC and there is no overriding TZ in the params, do UTC
  defp to_date_in_timezone(year, month, day, hour, minute, second, "Z", nil, _) do
    to_date_in_timezone(year, month, day, hour, minute, second, nil, "Etc/UTC", nil)
  end

  # when there is an undefined timezone, return a floating datetime
  defp to_date_in_timezone(year, month, day, hour, minute, second, _suffix, nil, nil) do
    case NaiveDateTime.new(year, month, day, hour, minute, second) do
      {:ok, datetime} -> datetime
      _ -> nil
    end
  end

  defp to_date_in_timezone(
         year,
         month,
         day,
         hour,
         minute,
         second,
         _suffix,
         target_tz,
         fallback_tz
       ) do
    case to_timezone(target_tz, fallback_tz) do
      nil ->
        # the target timezone is unrecognized, and no valid fallback was provided
        to_date_in_timezone(year, month, day, hour, minute, second, nil, nil, nil)

      timezone ->
        with {:ok, date} <- Date.new(year, month, day),
             {:ok, time} <- Time.new(hour, minute, second) do
          ICal.as_valid_datetime(date, time, timezone)
        else
          _ -> nil
        end
    end
  end

  @doc "Parses a local date string as a NaiveDatetime, returning `nil` on failure"
  @spec to_local_date(String.t()) :: NaiveDateTime.t() | nil
  def to_local_date(date_string) do
    # Ensure there is no trailing 'Z' by only passing in the first 15 characters.
    to_date_in_timezone(String.slice(date_string, 0, 15), nil, nil)
  end

  def to_integer(value, default \\ nil)
  def to_integer(nil, default), do: default
  def to_integer("", default), do: default
  def to_integer(value, _default) when is_number(value), do: value

  def to_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> number
      _ -> default
    end
  end

  def to_integer(_value, default), do: default

  def status(%ICal.Event{}, "TENTATIVE"), do: :tentative
  def status(%ICal.Event{}, "CONFIRMED"), do: :confirmed
  def status(%ICal.Todo{}, "NEEDS-ACTION"), do: :needs_action
  def status(%ICal.Todo{}, "COMPLETED"), do: :completed
  def status(%ICal.Todo{}, "IN-PROCESS"), do: :in_process
  def status(%ICal.Journal{}, "DRAFT"), do: :draft
  def status(%ICal.Journal{}, "FINAL"), do: :final
  def status(_, "CANCELLED"), do: :cancelled
  def status(_, _), do: nil
end
