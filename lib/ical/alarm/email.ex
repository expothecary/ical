defmodule ICal.Alarm.Email do
  @moduledoc "An email alarm with attendees (receipients), description, summary, and optional attachments and duration"

  defstruct attachments: [],
            attendees: [],
            description: "",
            summary: "",
            duration: nil

  @type t :: %__MODULE__{
          attachments: [ICal.Attachment.t()],
          attendees: [ICal.Attendee.t()],
          description: String.t(),
          summary: String.t(),
          duration: ICal.Duration.t() | nil
        }
end
