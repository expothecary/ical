defmodule ICal.TimezoneTest do
  use ExUnit.Case

  alias ICal.Test.Fixtures
  alias ICal.Test.Helper

  def separate_rrules(ics) do
    {rrules, lines} =
      ics
      |> Helper.unfold()
      |> String.split("\n", trim: true)
      |> Enum.split_with(&String.starts_with?(&1, "RRULE:"))

    {Enum.map_join(lines, &(&1 <> "\n")), rrules}
  end

  test "Deserializing calendar with timezones" do
    calendar =
      "timezones"
      |> Helper.test_data()
      |> ICal.from_ics()

    assert Enum.count(calendar.timezones) == 5

    Enum.each(calendar.timezones, fn {name, timezone} ->
      assert timezone == Fixtures.timezone(name)
    end)
  end

  test "Desierializing an empty buffer returns nil" do
    assert {"", nil} == ICal.Deserialize.Timezone.one("")
  end

  test "Desierializing an unterminated timezone does nothing" do
    assert %ICal{timezones: tz} = ICal.from_ics(Helper.test_data("timezone_broken"))
    assert Enum.empty?(tz)
  end

  test "Serializing a calendar with timezones" do
    calendar = %ICal{
      timezones: [Fixtures.timezone("America/New_York3"), Fixtures.timezone("Also Fictitious")],
      product_id: ""
    }

    # separate out the rrules as they are not stable in serialization due to map iteration order
    {calendar_parts, rrules} = ICal.to_ics(calendar) |> separate_rrules()

    assert Helper.test_data("timezones_serialized") == calendar_parts

    # just check the count of recurrence rules; rule serialization is tested in the recurrence tests
    assert Enum.count(rrules) == 4
  end
end
