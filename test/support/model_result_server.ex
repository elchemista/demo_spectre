defmodule DemoSpectre.Test.ModelResultServer do
  @moduledoc false
  use Spectre.Server, tools: DemoSpectre.AI
  alias DemoSpectre.Activities.OutreachServer

  # Inject at the provider result boundary, keeping the real Kinetic tool,
  # scoped Activity permissions, registered bindings and GAM admission afterwards.
  @impl true
  def handle_flow(_, input, ctx) do
    ctx =
      ctx
      |> assign(:email, "hello@atelier.example")
      |> assign(:contact, %{
        email: "hello@atelier.example",
        url: "http://127.0.0.1:4002/fixtures/studio",
        observations: [%{kind: :mailto, href: "mailto:hello@atelier.example"}]
      })
      |> assign(:url, "http://127.0.0.1:4002/fixtures/studio")
      |> assign(:job_active, true)

    OutreachServer.handle_result(
      :model,
      {:generated, %{text: input.text, model_output: input.text, planning: false}},
      ctx
    )
  end

  @impl true
  def handle_action(action, ctx), do: OutreachServer.handle_action(action, ctx)

  @impl true
  def handle_result(tag, result, ctx), do: OutreachServer.handle_result(tag, result, ctx)
  @impl true
  def handle_pending(pending, input, ctx), do: DemoSpectre.Pending.handle(pending, input, ctx)
end
