defmodule DemoSpectre.Mailer do
  @moduledoc "Builds email receipts for the demo's local Swoosh mailbox."
  use Swoosh.Mailer, otp_app: :demo_spectre

  import Swoosh.Email

  @doc "Delivers an admitted draft to the local mailbox and returns its receipt."
  @spec deliver_draft(String.t(), String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def deliver_draft(recipient, title, body)
      when is_binary(recipient) and is_binary(title) and is_binary(body) do
    email =
      new()
      |> from({"Spectre Demo", "demo@spectre.example"})
      |> to(recipient)
      |> subject(title)
      |> text_body(body)

    with {:ok, %{id: id}} <- deliver(email) do
      {:ok,
       %{
         message_id: id,
         to: recipient,
         subject: title,
         body: body,
         transport: "local mailbox"
       }}
    end
  end
end
