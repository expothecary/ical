defmodule ICal.Serialize do
  @moduledoc false

  # Escapes backslashes, commas, semicolons and newlines (LF, CRLF and a bare CR all become `\n`, so a value can never contain a raw line break)
  def value(x) when is_binary(x) do
    x
    |> String.replace(~r{([\\,;])}, "\\\\\\g{1}")
    |> String.replace(["\r\n", "\n", "\r"], ~S"\n")
  end

  def value(x) when is_integer(x), do: Integer.to_string(x)
  def value(x) when is_float(x), do: Float.to_string(x)

  # Convert DateTimes into ics-format strings
  # Timezones are dropped if they are not in UTC format as
  # those bleong in the TZID parameter
  def value(%DateTime{} = date_time) do
    format_string =
      if date_time.time_zone == "Etc/UTC" do
        "%Y%m%dT%H%M%SZ"
      else
        "%Y%m%dT%H%M%S"
      end

    Calendar.strftime(date_time, format_string)
  end

  # Convert Dates to UTC then into ics-format strings
  def value(%Date{} = timestamp) do
    Calendar.strftime(timestamp, "%Y%m%d")
  end

  # Convert NaiveDateTimesinto ics-format strings
  def value(%NaiveDateTime{} = timestamp) do
    Calendar.strftime(timestamp, "%Y%m%dT%H%M%S")
  end

  # This function converts Erlang timestamp tuples into DateTimes.
  # credo:disable-for-next-line
  def value({{year, month, day}, {hour, minute, second}} = timestamp)
      when is_integer(year) and
             is_integer(month) and month <= 12 and month >= 1 and
             is_integer(day) and day <= 31 and day >= 1 and
             is_integer(hour) and hour <= 23 and hour >= 0 and
             is_integer(minute) and minute <= 59 and minute >= 0 and
             is_integer(second) and second <= 59 and second >= 0 do
    timestamp
    |> NaiveDateTime.from_erl!()
    |> DateTime.from_naive!("Etc/UTC")
    |> value()
  end

  def value(%ICal.Duration{} = duration) do
    ICal.Serialize.Duration.property(duration)
  end

  def value({:geo, {lat, lon}}) do
    ["GEO:", to_string(lat), ?;, to_string(lon), ?\n]
  end

  def value(x) when is_atom(x), do: x |> to_string() |> String.upcase()
  def value(x), do: x

  def key(x) when is_atom(x), do: x |> to_string() |> String.upcase()
  def key(x) when not is_binary(x), do: to_string(x)
  def key(x), do: x

  @spec add_custom_properties(iolist(), ICal.custom_properties()) :: iolist()
  def add_custom_properties(acc, custom_properties) do
    Enum.reduce(
      custom_properties,
      acc,
      fn
        {key, %{params: params, value: v}}, acc when is_binary(key) ->
          param_string =
            Enum.map(params, fn {key, v} -> [?;, key, ?=, value(v)] end)

          acc ++ [key, param_string, ?:, v, ?\n]

        _, acc ->
          acc
      end
    )
  end

  def components(components) do
    components
    |> Enum.map(fn component ->
      Enum.map(component, fn
        {key, params, value} ->
          param_ics = Enum.map(params, fn {key, value} -> [?;, key, ?=, value(value)] end)
          [key, param_ics, ?:, value, ?\n]

        line ->
          [line, "\n"]
      end)
    end)
  end

  def date(key, %Date{} = date) do
    [key, ";VALUE=DATE:", value(date), ?\n]
  end

  def date(key, %NaiveDateTime{} = date) do
    [key, ?:, value(date), ?\n]
  end

  def date(key, %DateTime{time_zone: "Etc/UTC"} = date) do
    [key, ?:, value(date), ?\n]
  end

  def date(key, %DateTime{} = date) do
    [key, ";TZID=", date.time_zone, ?:, value(date), ?\n]
  end

  def kv(key, value) do
    [key, ?:, value(value), ?\n]
  end

  # create a key/value pair with a comma-separated list
  def to_comma_list_kv(key, values) do
    [key, ":", to_comma_list(values), "\n"]
  end

  # creates a conformant comma-separated list
  def to_comma_list(values) do
    values
    |> Enum.map(&value/1)
    |> Enum.intersperse(",")
  end

  def to_quoted_value(value) do
    [?", escaped_quotes(value), ?"]
  end

  # creates a conformant comma-separated list
  def to_quoted_comma_list(values) do
    values
    |> Enum.map(&to_quoted_value/1)
    |> Enum.intersperse(",")
  end

  def escaped_quotes(x) do
    String.replace(x, ~S|"|, ~S|\"|)
  end

  @max_line_octets 75

  @doc """
  Turns serialized iodata (lines ending in `\\n`) into a one-element iolist of RFC 5545 section 3.1 lines: each ends with CRLF, and lines longer than 75 octets are folded (CRLF and a space) without splitting a UTF-8 character.

  Limitations: this relies on values holding no raw line break (`value/1` escapes them), as every `\\n` or `\\r\\n` is taken as a line end. It is one pass over the whole output, with a validity check of up to 3 prefixes per fold, so the cost is linear in its size. Text that is not valid UTF-8 is cut at 75 octets wherever that falls.
  """
  @spec crlf_and_fold(iodata()) :: iolist()
  def crlf_and_fold(iodata) do
    folded =
      iodata
      |> IO.iodata_to_binary()
      |> String.split(~r/\r?\n/)
      |> Enum.map_join("\r\n", &fold_line/1)

    [folded]
  end

  defp fold_line(line) when byte_size(line) <= @max_line_octets, do: line

  defp fold_line(line) do
    {first, rest} = split_octets(line, @max_line_octets)
    first <> fold_rest(rest)
  end

  # continuation lines start with a space, so they hold one octet less of content
  defp fold_rest(""), do: ""

  defp fold_rest(rest) do
    {chunk, rest} = split_octets(rest, @max_line_octets - 1)
    "\r\n " <> chunk <> fold_rest(rest)
  end

  # the longest start of `text` that is at most `max` octets and ends on a character boundary
  defp split_octets(text, max) when byte_size(text) <= max, do: {text, ""}

  defp split_octets(text, max) do
    cut = Enum.find(max..1//-1, fn n -> String.valid?(binary_part(text, 0, n)) end) || max
    {binary_part(text, 0, cut), binary_part(text, cut, byte_size(text) - cut)}
  end
end
