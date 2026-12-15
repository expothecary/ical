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

    assert String.contains?(serialized, "X-1;P=1;P2=2:a\n")
    assert String.contains?(serialized, "X-2;P3=3;P4=4:b\n")
  end

  describe "RFC 5545 section 3.2 parameter values" do
    defp param_line(value) do
      Serialize.add_custom_properties([], %{"X-P" => %{params: %{"CN" => value}, value: "v"}})
      |> to_string()
    end

    test "a plain value stays unquoted" do
      assert param_line("Jane Doe") == "X-P;CN=Jane Doe:v\n"
    end

    test "a value with a comma, semicolon or colon is quoted, never backslash-escaped" do
      assert param_line("Doe, Jane") == "X-P;CN=\"Doe, Jane\":v\n"
      assert param_line("a;b") == "X-P;CN=\"a;b\":v\n"
      assert param_line("a:b") == "X-P;CN=\"a:b\":v\n"
    end

    test "a double quote is written as ^' (RFC 6868)" do
      assert param_line("Jane \"JD\" Doe") == "X-P;CN=Jane ^'JD^' Doe:v\n"
    end

    test "a line break is written as ^n and a caret as ^^ (RFC 6868)" do
      assert param_line("a\nb") == "X-P;CN=a^nb:v\n"
      assert param_line("a\r\nb") == "X-P;CN=a^nb:v\n"
      assert param_line("a^b") == "X-P;CN=a^^b:v\n"
    end

    # the parser unquotes a quoted value but does not decode RFC 6868, so only a quoted value round-trips
    test "a value with a comma is read back as the original" do
      event = %ICal.Event{
        uid: "p",
        dtstamp: ~U[2015-12-24 08:00:00Z],
        dtstart: ~U[2015-12-24 08:30:00Z],
        custom_properties: %{"X-P" => %{params: %{"CN" => "Doe, Jane"}, value: "v"}}
      }

      read = %ICal{events: [event]} |> ICal.to_ics() |> IO.iodata_to_binary() |> ICal.from_ics()

      assert %{"X-P" => %{params: %{"CN" => "Doe, Jane"}, value: "v"}} =
               hd(read.events).custom_properties
    end

    test "the parameters of an attendee are encoded the same way" do
      attendee = %ICal.Attendee{name: "mailto:jd@example.com", cname: "Doe, \"JD\""}
      assert attendee |> ICal.Serialize.Attendee.property() |> to_string() =~ ~s|;CN="Doe, ^'JD^'"|
    end
  end
end
