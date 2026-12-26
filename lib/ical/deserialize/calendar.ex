defmodule ICal.Deserialize.Calendar do
  @moduledoc false

  alias ICal.Deserialize

  def from_file(path) do
    case File.read(path) do
      {:ok, data} -> from_ics(data)
      {:error, reason} -> {:error, reason}
    end
  end

  def from_ics(data) when is_binary(data) do
    {_ending, calendar} = data |> unfold() |> next(%ICal{})
    calendar
  end

  # an unclosed component reads through to the end of the data, so data that
  # ends before END:VCALENDAR is truncated wherever it was cut
  def from_binary(<<"BEGIN:VCALENDAR", data::binary>>) do
    case data |> unfold() |> next(%ICal{}) do
      {:complete, calendar} -> {:ok, calendar}
      {:incomplete, _calendar} -> {:error, :incomplete_calendar}
    end
  end

  def from_binary(data) when is_binary(data), do: {:error, :not_a_calendar}

  # RFC 5545 section 3.1: lines are unfolded before they are parsed, as a fold may fall anywhere, eg. inside a property name or an escape
  defp unfold(data), do: :binary.replace(data, ["\r\n ", "\r\n\t", "\n ", "\n\t"], "", [:global])

  def next(<<>>, calendar), do: {:incomplete, calendar}
  def next(<<?\n, data::binary>>, calendar), do: next(data, calendar)

  def next(<<"BEGIN:VEVENT", data::binary>>, calendar) do
    case ICal.Deserialize.Event.one(data, calendar) do
      {data, nil} ->
        next(data, calendar)

      {data, event} ->
        calendar = %{calendar | events: calendar.events ++ [event]}
        next(data, calendar)
    end
  end

  def next(<<"BEGIN:VAVAILABILITY", data::binary>>, calendar) do
    case ICal.Deserialize.Availability.one(data, calendar) do
      {data, nil} ->
        next(data, calendar)

      {data, availability} ->
        calendar = %{calendar | availabilities: calendar.availabilities ++ [availability]}
        next(data, calendar)
    end
  end

  def next(<<"BEGIN:VJOURNAL", data::binary>>, calendar) do
    case ICal.Deserialize.Journal.one(data, calendar) do
      {data, nil} ->
        next(data, calendar)

      {data, journal} ->
        calendar = %{calendar | journals: calendar.journals ++ [journal]}
        next(data, calendar)
    end
  end

  def next(<<"BEGIN:VTIMEZONE", data::binary>>, calendar) do
    case ICal.Deserialize.Timezone.one(data) do
      {data, nil} ->
        next(data, calendar)

      {data, timezone} ->
        calendar = %{calendar | timezones: Map.put(calendar.timezones, timezone.id, timezone)}
        next(data, calendar)
    end
  end

  def next(<<"BEGIN:VTODO", data::binary>>, calendar) do
    case ICal.Deserialize.Todo.one(data, calendar) do
      {data, nil} ->
        next(data, calendar)

      {data, todo} ->
        calendar = %{calendar | todos: calendar.todos ++ [todo]}
        next(data, calendar)
    end
  end

  def next(<<"BEGIN:VCALENDAR", data::binary>>, calendar) do
    next(data, calendar)
  end

  def next(<<"BEGIN:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)

    {data, component} =
      Deserialize.gather_unrecognized_component(data, "END:#{value}", ["BEGIN:#{value}"])

    next(data, %{calendar | __other_components: calendar.__other_components ++ [component]})
  end

  def next(<<"PRODID:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    next(data, %{calendar | product_id: value})
  end

  def next(<<"NAME:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    next(data, %{calendar | name: value})
  end

  def next(<<"METHOD:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    next(data, %{calendar | method: value})
  end

  def next(<<"CALSCALE:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    next(data, %{calendar | scale: value})
  end

  def next(<<"VERSION:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    next(data, %{calendar | version: value})
  end

  # X-WR-TIMEZONE is a non-standard, but widely used, field
  # that allows setting the default timezone for the whole calendar
  def next(<<"X-WR-TIMEZONE:", data::binary>>, calendar) do
    {data, value} = Deserialize.value(data)
    tz = Deserialize.to_timezone(value, calendar.default_timezone)

    next(
      data,
      %{calendar | default_timezone: tz}
      |> add_custom_entry_value("X-WR-TIMEZONE", value)
    )
  end

  # only use X-WR-CALNAME if a name is not already set
  def next(<<"X-WR-CALNAME:", data::binary>>, %{name: nil} = calendar) do
    {data, value} = Deserialize.value(data)

    next(
      data,
      %{calendar | name: value}
      |> add_custom_entry_value("X-WR-CALNAME", value)
    )
  end

  # prevent losing other non-standard headers
  def next(<<"X-", data::binary>>, calendar) do
    {data, calendar} = ICal.Deserialize.parse_custom_property(data, calendar)
    next(data, calendar)
  end

  def next(<<"END:VCALENDAR", _data::binary>>, calendar) do
    {:complete, calendar}
  end

  def next(data, calendar) do
    next(Deserialize.skip_line(data), calendar)
  end

  defp add_custom_entry_value(calendar, key, value) do
    custom_entry = %{params: %{}, value: value}
    custom_properties = Map.put(calendar.custom_properties, key, custom_entry)
    %{calendar | custom_properties: custom_properties}
  end
end
