defmodule ICal.Serialize.Calendar do
  @moduledoc false

  alias ICal.Serialize

  @max_line_octets 75

  def to_ics(component_or_list, opts \\ [])

  def to_ics(components, opts) when is_list(components) do
    Enum.map(components, &to_ics(&1, opts))
  end

  def to_ics(component, opts) do
    iodata = serialize(component)

    # folding needs each line whole (its name, parameters and value), so only then is the output rendered into one binary
    if opts[:fold],
      do: iodata |> IO.iodata_to_binary() |> fold(@max_line_octets),
      else: iodata
  end

  defp serialize(%ICal{} = calendar) do
    []
    |> start_calendar(calendar)
    |> scale(calendar)
    |> version(calendar)
    |> product_id(calendar)
    |> method(calendar)
    |> Serialize.add_custom_properties(calendar.custom_properties)
    |> timezones(calendar)
    |> events(calendar)
    |> todos(calendar)
    |> journals(calendar)
    |> availabilities(calendar)
    |> other_components(calendar)
    |> end_calendar(calendar)
  end

  defp serialize(%ICal.Event{} = event) do
    ICal.Serialize.Event.component(event)
  end

  defp serialize(%ICal.Todo{} = event) do
    ICal.Serialize.Todo.component(event)
  end

  # RFC 5545 section 3.1: cuts CRLF-ended lines longer than `max` octets, `max` being what is left for the current one (a continuation starts with a space, so it holds one octet less). `byte_slice` drops a character that the limit would split.
  defp fold("", _max), do: []

  defp fold(text, max) do
    case :binary.match(text, "\r\n", scope: {0, min(byte_size(text), max + 2)}) do
      {at, 2} ->
        length = at + 2
        <<line::binary-size(^length), rest::binary>> = text
        [line | fold(rest, @max_line_octets)]

      :nomatch ->
        size =
          case byte_size(String.byte_slice(text, 0, max)) do
            # only bytes that are not UTF-8 can leave nothing
            0 -> min(byte_size(text), max)
            size -> size
          end

        <<chunk::binary-size(^size), rest::binary>> = text

        case rest do
          "" -> [chunk]
          _ -> [chunk, "\r\n " | fold(rest, @max_line_octets - 1)]
        end
    end
  end

  defp start_calendar(acc, _calendar), do: acc ++ ["BEGIN:VCALENDAR\r\n"]
  defp end_calendar(acc, _calendar), do: acc ++ ["END:VCALENDAR\r\n"]

  defp scale(acc, %{scale: nil}), do: acc
  defp scale(acc, calendar), do: acc ++ ["CALSCALE:", calendar.scale, "\r\n"]

  defp method(acc, %{method: nil}), do: acc
  defp method(acc, calendar), do: acc ++ ["METHOD:", calendar.method, "\r\n"]

  defp version(acc, %{version: nil}), do: acc ++ ["VERSION:2.0\r\n"]
  defp version(acc, calendar), do: acc ++ ["VERSION:", calendar.version, "\r\n"]

  defp product_id(acc, %{product_id: nil}),
    do: acc ++ ["PRODID:", ICal.default_product_id(), "\r\n"]

  defp product_id(acc, calendar), do: acc ++ ["PRODID:", calendar.product_id, "\r\n"]

  defp timezones(acc, calendar) do
    acc ++ Enum.map(calendar.timezones, &ICal.Serialize.Timezone.component/1)
  end

  defp events(acc, calendar) do
    acc ++ Enum.map(calendar.events, &ICal.Serialize.Event.component/1)
  end

  defp todos(acc, calendar) do
    acc ++ Enum.map(calendar.todos, &ICal.Serialize.Todo.component/1)
  end

  defp journals(acc, calendar) do
    acc ++ Enum.map(calendar.journals, &ICal.Serialize.Journal.component/1)
  end

  defp availabilities(acc, calendar) do
    acc ++ Enum.map(calendar.availabilities, &ICal.Serialize.Availability.component/1)
  end

  defp other_components(acc, calendar) do
    acc ++ Serialize.components(calendar.__other_components)
  end
end
