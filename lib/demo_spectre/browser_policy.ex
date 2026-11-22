defmodule DemoSpectre.BrowserPolicy do
  @moduledoc "Keeps fixture navigation separate from the public mission browser."

  @doc "Validates a mission URL and selects its browser. Public validation can resolve DNS."
  @spec target(String.t(), keyword()) ::
          {:ok, :fixture | :public} | {:error, :public_url_required}
  def target(url, opts \\ []) do
    if fixture?(url) do
      {:ok, :fixture}
    else
      policy = [network_policy: :public] ++ Keyword.take(opts, [:resolver])

      case SpectreLens.URLPolicy.validate(url, policy) do
        {:ok, _url} -> {:ok, :public}
        {:error, _reason} -> {:error, :public_url_required}
      end
    end
  end

  @doc "Authorizes only fixture navigation; existing tab reads keep their policy."
  @spec authorize(atom(), map(), keyword()) :: :ok | {:error, atom()}
  def authorize(operation, args, _opts) when operation in [:open, :look] do
    case Map.get(args, "url") || Map.get(args, :url) do
      nil ->
        :ok

      url ->
        if fixture?(url), do: :ok, else: {:error, :use_local_fixture_url}
    end
  end

  def authorize(_, _, _), do: {:error, :operation_not_enabled}

  @spec fixture?(term()) :: boolean()
  defp fixture?(url) when is_binary(url) do
    uri = URI.parse(url)

    uri.host == "127.0.0.1" and uri.path in ["/fixtures/studio", "/fixtures/no-email"] and
      uri.port == DemoSpectreWeb.Endpoint.config(:http)[:port] and uri.scheme == "http" and
      is_nil(uri.userinfo) and is_nil(uri.query) and is_nil(uri.fragment)
  end

  defp fixture?(_url), do: false
end
