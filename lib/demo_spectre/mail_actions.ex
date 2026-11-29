defmodule DemoSpectre.MailActions do
  @moduledoc "Kinetic action catalog. The admitted host executor records this local receipt."
  use SpectreKinetic
  require Logger
  @al ~s(SEND EMAIL TO="hello@atelier.example" BODY="Hello from Spectre")
  @doc "Delivers the admitted message to the local mailbox."
  @spec send_email(String.t(), String.t()) :: {:ok, map()} | {:error, term()}
  def send_email(to, body), do: DemoSpectre.Mailer.deliver_draft(to, "Messaggio da Spectre", body)

  @al ~s(LOG HELLO MESSAGE="hello")
  @doc "Writes the requested hello only when the admitted host executor invokes the action."
  @spec log_hello(String.t()) :: {:ok, map()}
  def log_hello(message) when message == "hello" do
    Logger.info("[demo.kinetic] hello")
    {:ok, %{message: "hello", destination: "Logger"}}
  end
end
