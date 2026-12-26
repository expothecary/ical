defmodule ICalTest.Alarms do
  use ExUnit.Case

  alias ICal.Test.Fixtures
  use ICal.Test.Helper

  test "Deserializing an event with alarms" do
    ics = Helper.test_data("event_with_alarms")

    expected =
      "BEGIN:VEVENT\nBEGIN:VALARM\nREPEAT:4\nTRIGGER:19970317T133000Z\nACTION:AUDIO\nATTACH;FMTTYPE=audio/basic:ftp://example.com/pub/sounds/bell-01.aud\nDURATION:PT15M\nEND:VALARM\nBEGIN:VALARM\nREPEAT:4\nTRIGGER:20800317T133000Z\nACTION:AUDIO\nATTACH;FMTTYPE=audio/basic:ftp://example.com/pub/sounds/bell-01.aud\nEND:VALARM\nBEGIN:VALARM\nREPEAT:2\nTRIGGER:-PT30M\nACTION:DISPLAY\nDESCRIPTION:Breakfast meeting with executive\\nteam at 8:30 AM EST.\nDURATION:PT15M\nEND:VALARM\nBEGIN:VALARM\nTRIGGER;RELATED:END:-P2D\nACTION:EMAIL\nATTENDEE:mailto:john_doe@example.com\nATTACH;FMTTYPE=application/msword:http://example.com/templates/agenda.doc\nDESCRIPTION:A draft agenda needs to be sent out to the attendees to the weekly managers meeting (MGR-LIST). Attached is a pointer the document template for the agenda file.\nSUMMARY:*** REMINDER: SEND AGENDA FOR WEEKLY STAFF MEETING ***\nEND:VALARM\nBEGIN:VALARM\nTRIGGER;RELATED:START:P2D\nACTION:DISPLAY\nDESCRIPTION:BOINK\nX-Extra:Yep\nEND:VALARM\nBEGIN:VALARM\nTRIGGER:\nACTION:SomethingUnique\nEND:VALARM\nDTSTAMP:20260217T215102Z\nDTSTART:20200917T143000Z\nUID:1\nEND:VEVENT\n"

    {_, event} = ICal.Deserialize.Event.one(ics, %ICal{})
    assert Enum.count(event.alarms) == 6

    [alarm1, alarm2, alarm3, alarm4, alarm5, alarm6] = event.alarms

    assert Fixtures.alarm(:audio) == alarm1

    assert Fixtures.alarm(:audio_no_duration) == alarm2
    assert Fixtures.alarm(:display) == alarm3
    assert Fixtures.alarm(:email) == alarm4
    assert Fixtures.alarm(:display_start) == alarm5
    assert Fixtures.alarm(:custom) == alarm6

    event
    |> ICal.Serialize.Event.component()
    |> assert_fully_contains(expected)
  end

  test "a display alarm keeps its duration and repeat through serializing and parsing" do
    assert_round_trips(Fixtures.alarm(:display))
  end

  test "an email alarm keeps its duration and repeat through serializing and parsing" do
    %{action: action, trigger: trigger} = alarm = Fixtures.alarm(:email)
    duration = %ICal.Duration{time: {0, 15, 0}}

    # not relative to start or end, as `RELATED` doesn't yet survive a round trip
    assert_round_trips(%{
      alarm
      | action: %{action | duration: duration},
        trigger: %{trigger | repeat: 2, relative_to: nil}
    })
  end

  defp assert_round_trips(alarm) do
    calendar = %ICal{
      events: [%ICal.Event{uid: "1", dtstamp: ~U[2026-02-17 21:51:02Z], alarms: [alarm]}]
    }

    assert %ICal{events: [%{alarms: [parsed]}]} =
             calendar |> ICal.to_ics() |> IO.iodata_to_binary() |> ICal.from_ics()

    assert parsed == alarm
  end

  test "Alarm.one/2 handles premature end of date" do
    assert {<<>>, nil} == ICal.Deserialize.Alarm.one(<<>>, %ICal{})
  end
end
