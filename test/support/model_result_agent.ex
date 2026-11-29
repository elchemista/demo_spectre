defmodule DemoSpectre.Test.ModelResultAgent do
  @moduledoc false
  use Spectre.Agent, stack: DemoSpectre.AI, server: DemoSpectre.AgentServer
  router(strategies: [:regex])

  activity(DemoSpectre.Test.ModelResultActivity,
    as: :outreach,
    governed: [{{:activity_mount, :outreach}, :kinetic, :send_email}, :save_report]
  )
end
