defmodule DemoSpectre.MissionTools do
  @moduledoc "The website mission's Lens lookup and GAM-governed draft operations."
  use Spectre.Stack.Installable, id: :website_mission, version: "0.1.0", spectre: "~> 0.4.1"
  @behaviour Spectre.Server.GAM.EffectAdapter

  alias DemoSpectre.{BrowserPolicy, Contacts, Events, History, Mailer, MissionDrafts}
  alias Spectre.Lens.ServerTool, as: LensTool
  alias Spectre.Server.Planning

  @effect_args [observation_id: :string, to: :string, subject: :string, body: :string]
  @draft_fields Enum.map(Keyword.keys(@effect_args), &Atom.to_string/1)

  if Code.ensure_loaded?(Spectre.Integration) do
    @impl Spectre.Stack.Installable
    def integration(_config) do
      Spectre.Integration.new()
      |> Spectre.Integration.tool(:analyse_site, __MODULE__,
        args: [url: :string],
        description: "Read the specified web page with Lens and find its observed contact.",
        retry: :safe
      )
      |> Spectre.Integration.tool(:save_draft, __MODULE__,
        args: @effect_args,
        description: "Save an email draft for an observation from analyse_site.",
        governed: :save_draft
      )
      |> Spectre.Integration.tool(:send_draft, __MODULE__,
        args: @effect_args,
        description: "Deliver the saved draft to the development mailbox.",
        governed: :send_draft
      )
      |> Spectre.Integration.tool(:resume_draft, __MODULE__, args: [draft_ref: :string])
      |> Spectre.Integration.tool(:delivery_status, __MODULE__,
        args: [draft_ref: :string],
        retry: :safe
      )
      |> Spectre.Integration.activity(:outreach, DemoSpectre.OutreachActivity)
    end
  end

  @impl Spectre.Stack.Installable
  def effects(_config) do
    Map.new([:save_draft, :send_draft], fn operation ->
      {operation,
       %{
         contract: 1,
         adapter: __MODULE__,
         operation: operation,
         side_effect: :non_idempotent,
         material: :arguments,
         partition: [:subject],
         schema_hash: nil,
         config: %{}
       }}
    end)
  end

  @doc "Validates and freezes the arguments shown for admission."
  @spec prepare(atom(), map(), map()) :: {:ok, map()} | {:error, term()}
  def prepare(:analyse_site, %{"url" => url}, %{agent: agent}) when is_binary(url) do
    with {:ok, config} <- Spectre.Lens.config(agent),
         do: LensTool.prepare(:look, %{"target" => %{"url" => url}}, %{config: config})
  end

  def prepare(operation, %{"draft_ref" => id}, _)
      when operation in [:resume_draft, :delivery_status] and is_binary(id) and
             byte_size(id) == 36,
      do: {:ok, %{"draft_ref" => id}}

  def prepare(
        operation,
        %{"observation_id" => id, "to" => to, "subject" => subject, "body" => body} = args,
        _trusted
      )
      when operation in [:save_draft, :send_draft] and is_binary(id) and is_binary(to) and
             is_binary(subject) and is_binary(body) and byte_size(id) == 36 and
             byte_size(to) in 1..254 and byte_size(subject) in 1..240 and
             byte_size(body) in 1..4_000 do
    if String.contains?(subject, ["\r", "\n", <<0>>]),
      do: {:error, :invalid_draft_subject},
      else: {:ok, Map.take(args, @draft_fields)}
  end

  def prepare(_, _, _), do: {:error, :invalid_mission_arguments}

  @doc "Reads a page with Lens in the appropriate browser inside the tool worker."
  @spec invoke(:analyse_site | :resume_draft | :delivery_status, map(), map()) ::
          {:ok, term()} | {:error, term()}
  def invoke(:analyse_site, %{"url" => url} = args, %{service_context: context}) do
    with {:ok, target} <- BrowserPolicy.target(url),
         {:ok, {:ok, page}} <- LensTool.project(:look, look(target, args, context)) do
      {:ok, observe(page, context)}
    else
      {:error, :public_url_required} ->
        {:ok, %{analysis_error: "Per analizzare la pagina serve un URL HTTP(S) pubblico."}}

      _error ->
        {:ok, %{analysis_error: "Lens non è riuscito a leggere la pagina."}}
    end
  end

  def invoke(:resume_draft, %{"draft_ref" => id}, %{
        service_context: %{identity: %{subject: subject}, activity: %{ref: activity}}
      }),
      do: MissionDrafts.resume(subject, id, activity)

  def invoke(:delivery_status, %{"draft_ref" => id}, %{
        service_context: %{identity: %{subject: subject}, activity: %{ref: activity}}
      }) do
    with {:ok, :unclaimed} <- MissionDrafts.delivery_state(subject, activity, id),
         {:ok, :editable} <- History.delivery_status("demo:" <> subject, activity, id),
         {:ok, :unclaimed} <- MissionDrafts.delivery_state(subject, activity, id) do
      {:ok, :editable}
    end
  end

  @spec look(:fixture | :public, map(), Spectre.Server.Context.t()) ::
          {:ok, SpectreLens.View.t()} | {:error, term()}
  defp look(:fixture, args, context) do
    with {:ok, config} <- Spectre.Lens.config(context.agent),
         do: LensTool.invoke(:look, args, %{service_context: context, config: config})
  end

  defp look(:public, %{"url" => url}, _context) do
    with {:ok, runtime} <- SpectreLens.open(network_policy: :public) do
      try do
        with {:ok, tab} <- SpectreLens.new_tab(runtime, url: url, timeout: 12_000) do
          SpectreLens.look(tab, include: [:markdown, :semantic_text, :links])
        end
      after
        SpectreLens.close(runtime)
      end
    end
  end

  @doc "Returns the analysis as portable data for Directive."
  @spec project(atom(), {:ok, term()} | {:error, term()}) :: {:ok, term()}
  def project(:analyse_site, {:ok, data}), do: {:ok, data}
  def project(_, result), do: {:ok, result}

  defp observe(page, %{identity: %{subject: subject}, activity: %{ref: activity}}) do
    title =
      (page.title || page.url)
      |> String.replace(~r/[\r\n]+/, " ")
      |> String.slice(0, 120)

    analysis = %{
      url: page.url,
      title: title,
      text: String.slice(Map.get(page, :semantic_text) || "", 0, 1_200),
      contact: nil
    }

    Events.publish(subject, :tool, %{
      tool: :lens,
      action: :analyse_site,
      title: title,
      result: analysis.text
    })

    case Contacts.select(page) do
      {:ok, %{email: contact}} ->
        observation = Spectre.Identity.uuid7()

        case MissionDrafts.observe(subject, activity, observation, contact) do
          :ok -> Map.merge(analysis, %{contact: contact, observation_id: observation})
          {:error, _} -> %{analysis_error: "Non è stato possibile registrare il contatto."}
        end

      {:error, _} ->
        analysis
    end
  end

  @impl Spectre.Server.GAM.EffectAdapter
  def execute_effect(
        :save_draft,
        %{"observation_id" => id, "to" => to, "subject" => subject, "body" => body} = args,
        %{identity: %{subject: owner}, activity: %{ref: activity}} = context
      ) do
    with :ok <- validate_with_kinetic(args, context),
         {:ok, storage_ref} <- MissionDrafts.save(owner, activity, id, args) do
      Events.publish(owner, :tool, %{tool: :kinetic, action: :prepare_draft})

      Events.publish(owner, :draft, %{
        activity: activity,
        reference: id,
        to: to,
        subject: subject,
        body: body,
        storage_ref: storage_ref
      })

      {:ok, %{draft_ref: id, storage_ref: storage_ref}}
    else
      {:error, :mission_store_write_uncertain} = error -> ambiguous(error)
      {:error, reason} -> {:error, :definitive_no_effect, reason}
    end
  end

  def execute_effect(
        :send_draft,
        %{"observation_id" => id, "to" => to, "subject" => subject, "body" => body} = args,
        %{identity: %{subject: owner}, activity: %{ref: activity}}
      ) do
    with {:ok, %{arguments: ^args}} <- MissionDrafts.fetch(owner, activity, id),
         :ok <- MissionDrafts.claim_delivery(owner, activity, id) do
      case Mailer.deliver_draft(to, subject, body) do
        {:ok, result} -> {:ok, Map.put(result, :draft_ref, id)}
        {:error, reason} -> {:error, :ambiguous, reason}
      end
    else
      {:ok, _other_draft} -> {:error, :definitive_no_effect, :draft_changed}
      {:error, :mission_store_write_uncertain} = error -> ambiguous(error)
      {:error, reason} -> {:error, :definitive_no_effect, reason}
    end
  end

  def execute_effect(_, _, _), do: {:error, :definitive_no_effect, :invalid_mission_effect}

  defp ambiguous({:error, reason}), do: {:error, :ambiguous, reason}

  defp validate_with_kinetic(%{"to" => to, "body" => body}, context) do
    al = "<al>SEND EMAIL TO=" <> Jason.encode!(to) <> " BODY=" <> Jason.encode!(body) <> "</al>"
    args = %{"to" => to, "body" => body}
    context = Map.merge(%{routing: %{}, memory: nil, assigns: %{}, input: nil}, context)

    case Planning.prepare(al, context) do
      {:ok, %{actions: [%{operation: {:kinetic, :send_email}, args: ^args}]}} -> :ok
      _other -> {:error, :invalid_email_action}
    end
  end
end
