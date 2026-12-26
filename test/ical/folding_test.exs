defmodule ICal.FoldingTest do
  use ExUnit.Case

  defp calendar_with(description) do
    %ICal{
      events: [
        %ICal.Event{
          uid: "fold-test",
          summary: "Folding",
          dtstamp: ~U[2015-12-24 08:00:00Z],
          dtstart: ~U[2015-12-24 08:30:00Z],
          dtend: ~U[2015-12-24 08:45:00Z],
          description: description
        }
      ]
    }
  end

  defp serialize(calendar, opts \\ [fold: true]),
    do: calendar |> ICal.to_ics(opts) |> IO.iodata_to_binary()

  defp physical_lines(ics), do: String.split(ics, "\r\n", trim: true)

  defp assert_crlf_only(ics) do
    assert String.ends_with?(ics, "\r\n")
    refute ics |> String.replace("\r\n", "") |> String.contains?(["\n", "\r"])
  end

  test "is off unless asked for" do
    description = String.duplicate("abcdefghij", 40)
    calendar = calendar_with(description)

    for ics <- [calendar |> ICal.to_ics() |> IO.iodata_to_binary(), serialize(calendar, [])] do
      assert "DESCRIPTION:" <> description in physical_lines(ics)
    end
  end

  test "leaves the default output as iodata, not joined into one binary" do
    ics = ICal.to_ics(calendar_with("short"))

    assert length(List.flatten(ics)) > 1
    assert "BEGIN:VCALENDAR\r\n" in List.flatten(ics)
  end

  test "cuts a long line into lines of at most 75 octets, continuations starting with one space" do
    ics = serialize(calendar_with(String.duplicate("abcdefghij", 40)))
    lines = physical_lines(ics)

    assert Enum.all?(lines, &(byte_size(&1) <= 75))

    [first, second | _] =
      Enum.drop_while(lines, &(not String.starts_with?(&1, "DESCRIPTION:")))

    assert byte_size(first) == 75
    assert String.starts_with?(second, " defghij")
    assert_crlf_only(ics)
  end

  test "leaves a line of 75 octets whole, and folds one of 76 once" do
    # "DESCRIPTION:" is 12 octets
    exact = serialize(calendar_with(String.duplicate("a", 63)))
    over = serialize(calendar_with(String.duplicate("a", 64)))

    assert "DESCRIPTION:" <> String.duplicate("a", 63) in physical_lines(exact)
    refute exact =~ "\r\n "
    assert over =~ "DESCRIPTION:" <> String.duplicate("a", 63) <> "\r\n a\r\n"
  end

  test "never splits a multibyte character" do
    for filler <- 1..4, char <- ["é", "€", "😀"] do
      description = String.duplicate("a", filler) <> String.duplicate(char, 120)
      ics = serialize(calendar_with(description))

      assert String.valid?(ics)
      assert Enum.all?(physical_lines(ics), &(String.valid?(&1) and byte_size(&1) <= 75))
    end
  end

  test "folds each calendar of a list" do
    calendar = calendar_with(String.duplicate("abcdefghij", 40))

    assert [_, _] = result = ICal.to_ics([calendar, calendar], fold: true)

    for ics <- result do
      lines = ics |> IO.iodata_to_binary() |> physical_lines()
      assert Enum.all?(lines, &(byte_size(&1) <= 75))
    end
  end

  test "a long quoted parameter is read back wherever the folds fall" do
    for length <- 40..200 do
      cname = "Doe, " <> String.duplicate("a", length)
      attendee = %ICal.Attendee{name: "mailto:jane@example.com", cname: cname}
      calendar = calendar_with("Short")
      [event] = calendar.events

      %ICal{events: [parsed]} =
        %{calendar | events: [%{event | attendees: [attendee]}]}
        |> serialize()
        |> ICal.from_ics()

      assert [%ICal.Attendee{cname: ^cname, name: "mailto:jane@example.com"}] = parsed.attendees
    end
  end

  # other producers may fold anywhere: inside a name, a parameter, a quoted string or an escape
  test "a line folded at any position is read as the unfolded line" do
    for line <- [
          ~S|SUMMARY:one\, two\nthree\\four|,
          ~S|ATTENDEE;CN="Doe, Jane";ROLE=CHAIR;MEMBER="mailto:a@x.y","mailto:b@x.y":mailto:j@x.y|,
          ~S|DURATION:PT1H30M|,
          ~S|REQUEST-STATUS:2.0;Success|,
          ~S|SEQUENCE:12|,
          ~S|CATEGORIES:one,two|
        ],
        at <- 1..(byte_size(line) - 1),
        fold <- ["\r\n ", "\r\n\t", "\n "] do
      <<head::binary-size(^at), tail::binary>> = line

      assert parse_event(head <> fold <> tail) == parse_event(line),
             "folded after #{inspect(head)} with #{inspect(fold)}"
    end
  end

  defp parse_event(line) do
    ics = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\n#{line}\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
    assert {:ok, calendar} = ICal.from_binary(ics)
    assert ICal.from_ics(ics) == calendar
    calendar
  end

  test "folded output parses back to the same calendar" do
    descriptions = [
      String.duplicate("abcdefghij", 40),
      String.duplicate("é€😀 ", 80),
      "First line\n" <> String.duplicate("word ", 60)
    ]

    # one of the filler lengths puts a fold inside an escape
    escapes = for filler <- 0..1, do: String.duplicate("a", filler) <> String.duplicate(",", 120)

    for description <- descriptions ++ escapes do
      calendar = calendar_with(description)
      assert %ICal{events: events} = calendar |> serialize() |> ICal.from_ics()
      assert events == calendar.events
    end
  end

  test "a folded calendar with several components parses back to the same calendar" do
    calendar = ICal.Test.Fixtures.calendar(:with_components)

    [timezone] = calendar.timezones

    assert calendar |> serialize() |> ICal.from_ics() ==
             %{calendar | timezones: %{timezone.id => timezone}}
  end
end
