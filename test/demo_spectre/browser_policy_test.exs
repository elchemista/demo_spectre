defmodule DemoSpectre.BrowserPolicyTest do
  use ExUnit.Case, async: true

  alias DemoSpectre.BrowserPolicy

  test "allows the public site in missions and keeps the existing fixture policy" do
    public_url = "https://elchemista.com/en"

    resolver = fn
      ~c"elchemista.com", :inet -> {:ok, [{1, 1, 1, 1}]}
      _, _ -> {:error, :nxdomain}
    end

    assert {:ok, :public} = BrowserPolicy.target(public_url, resolver: resolver)
    assert {:error, _} = BrowserPolicy.authorize(:look, %{"url" => public_url}, [])

    port = DemoSpectreWeb.Endpoint.config(:http)[:port]
    fixture = "http://127.0.0.1:#{port}/fixtures/studio"
    assert {:ok, :fixture} = BrowserPolicy.target(fixture)
    assert :ok = BrowserPolicy.authorize(:look, %{"url" => fixture}, [])
    assert {:error, :public_url_required} = BrowserPolicy.target(fixture <> "?extra=1")
  end

  test "rejects private destinations, non-web URLs and embedded credentials" do
    for url <- [
          "http://127.0.0.1/dev/mailbox",
          "http://169.254.169.254/latest/meta-data/",
          "http://[::1]/",
          "file:///etc/passwd",
          "https://user:secret@1.1.1.1/"
        ] do
      assert {:error, :public_url_required} = BrowserPolicy.target(url)
    end

    assert {:error, :public_url_required} =
             BrowserPolicy.target("http://127.0.0.1/dev/mailbox", network_policy: :any)
  end

  test "rejects a hostname when any resolved address is private" do
    resolver = fn
      ~c"elchemista.com", :inet -> {:ok, [{1, 1, 1, 1}]}
      ~c"elchemista.com", :inet6 -> {:ok, [{0, 0, 0, 0, 0, 0, 0, 1}]}
    end

    assert {:error, :public_url_required} =
             BrowserPolicy.target("https://elchemista.com/en", resolver: resolver)
  end
end
