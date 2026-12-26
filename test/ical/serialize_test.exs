defmodule ICal.SerializeTest do
  use ExUnit.Case

  alias ICal.Serialize

  test "Serializing parameters lists" do
    params = %{
      "X-1" => %{params: %{"P" => "1", "P2" => "2"}, value: "a"},
      "X-2" => %{params: %{"P3" => "3", "P4" => "4"}, value: "b"},
      "X-3" => "garbage"
    }

    serialized = Serialize.add_custom_properties([], params) |> to_string()

    assert String.contains?(serialized, "X-1;P=1;P2=2:a\r\n")
    assert String.contains?(serialized, "X-2;P3=3;P4=4:b\r\n")
  end

  describe "RFC 5545 section 3.1 line endings" do
    defp assert_crlf_only(ics) do
      assert String.ends_with?(ics, "\r\n")
      refute ics |> String.replace("\r\n", "") |> String.contains?(["\n", "\r"])
    end

    test "every line of every component ends with CRLF and none with a bare LF" do
      calendar = ICal.Test.Fixtures.calendar(:with_components)

      calendar = %{
        calendar
        | method: "PUBLISH",
          journals: [%ICal.Journal{uid: "journal", dtstamp: ~U[2015-12-24 08:00:00Z]}],
          custom_properties: %{"X-CUSTOM" => %{params: %{}, value: "value"}}
      }

      calendar |> ICal.to_ics() |> IO.iodata_to_binary() |> assert_crlf_only()
    end

    test "a bare CR in a text value cannot break a line" do
      event = %ICal.Event{
        uid: "cr",
        dtstamp: ~U[2015-12-24 08:00:00Z],
        description: "one\rtwo\r\nthree"
      }

      %ICal{events: [event]} |> ICal.to_ics() |> IO.iodata_to_binary() |> assert_crlf_only()
    end

    test "a calendar with several components parses back to the same calendar" do
      calendar = ICal.Test.Fixtures.calendar(:with_components)

      [timezone] = calendar.timezones

      assert calendar |> ICal.to_ics() |> IO.iodata_to_binary() |> ICal.from_ics() ==
               %{calendar | timezones: %{timezone.id => timezone}}
    end
  end
end
