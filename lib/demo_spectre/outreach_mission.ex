defmodule DemoSpectre.OutreachMission do
  @moduledoc "Starts the website mission and supplies its reproducible development reasoner."
  alias DemoSpectre.OutreachActivity
  alias Spectre.Server

  @native_directive match?({:module, OutreachActivity}, Code.ensure_compiled(OutreachActivity)) and
                      function_exported?(OutreachActivity, :__spectre_activity__, 0)

  @doc "Reports whether the selected dependencies provide native Directive Activities."
  @spec available?() :: boolean()
  def available?, do: @native_directive

  @doc "Starts a draft-only or development delivery mission for a web page."
  @spec start(Server.Context.t(), String.t(), String.t(), String.t() | nil) :: Server.Context.t()
  def start(ctx, mode, url, request \\ nil)

  if @native_directive do
    alias DemoSpectre.Events

    @delivery_scope [{:website_mission, :send_draft}, {:website_mission, :delivery_status}]

    def start(ctx, mode, url, request) do
      tools = %{
        "analyse_site" => {:website_mission, :analyse_site},
        "save_draft" => {:website_mission, :save_draft}
      }

      send? = mode == "invia"
      scope = Map.values(tools)
      scope = if send?, do: @delivery_scope ++ scope, else: scope

      Events.publish(ctx.identity.subject, :tool, %{tool: :directive, action: :start_mission})

      Server.start_activity(
        ctx,
        {:website_mission, :outreach},
        %{
          goal: goal(),
          context: %{demo_website_mail: %{url: url, request: request}},
          send_after_save: send?,
          tools: tools,
          max_iterations: 12
        },
        scope: scope
      )
    end

    @doc "Starts a new Activity for an undelivered draft of this session."
    @spec resume(Server.Context.t(), String.t()) :: Server.Context.t()
    def resume(ctx, ref) do
      Server.start_activity(ctx, {:website_mission, :outreach}, %{resume_draft: ref},
        scope: [{:website_mission, :resume_draft} | @delivery_scope]
      )
    end

    defp goal do
      "Use context.last_result to decide the next step. " <>
        "When last_result is null, invoke analyse_site once with the exact URL in the mission context. " <>
        "When last_result is a page analysis containing contact and observation_id, invoke save_draft. " <>
        "Pass the observation_id, the exact contact as to, an email subject, and a short Italian email body. " <>
        "Use the customer's optional request to choose the content of the email."
    end
  else
    def start(ctx, _mode, _url, _request), do: unavailable(ctx)
    def resume(ctx, _ref), do: unavailable(ctx)

    defp unavailable(ctx) do
      Server.respond(ctx, "Per le missioni servono Spectre 0.4.1 e Directive 0.2.0.")
    end
  end

  @doc "Returns the next Directive decision for one rendered local-provider prompt."
  @spec deterministic(String.t()) :: {:ok, String.t()} | {:error, :invalid_mission_context}
  def deterministic(prompt_data) do
    with [escaped] <-
           Regex.run(~r/<spectre-data trust="data">([^<]*)<\/spectre-data>/, prompt_data,
             capture: :all_but_first
           ),
         {:ok, %{"context" => context}} <- escaped |> unescape_data() |> Jason.decode() do
      case get_in(context, ["mission", "context", "demo_website_mail"]) do
        nil -> DemoSpectre.ChatMission.next(context)
        mission -> next_decision(context, mission)
      end
      |> Jason.encode()
    else
      _ -> {:error, :invalid_mission_context}
    end
  end

  defp unescape_data(value) do
    value
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&amp;", "&")
  end

  defp next_decision(%{"last_result" => nil}, %{"url" => url}),
    do: invoke("analyse_site", %{"url" => url})

  defp next_decision(%{"last_result" => %{"contact" => contact} = analysis}, _mission)
       when is_binary(contact),
       do: invoke("save_draft", draft(analysis))

  defp next_decision(_context, _mission),
    do: %{"kind" => "complete_mission", "result" => "Missione terminata."}

  defp draft(%{"observation_id" => id, "contact" => contact, "title" => title}) do
    %{
      "observation_id" => id,
      "to" => contact,
      "subject" => "Informazioni su #{title}",
      "body" =>
        "Ciao, ho visitato la pagina di #{title}. Mi piacerebbe conoscere meglio i vostri progetti."
    }
  end

  defp invoke(target, args), do: %{"kind" => "invoke", "target" => target, "args" => args}
end
