defmodule DemoSpectre.Payloads do
  @moduledoc """
  Optional application-owned file storage for Spectre payloads.

  References are random object IDs. Files are private to the OS user and kept
  outside PostgreSQL. This example does not encrypt content; applications can
  replace these two callbacks with encryption, object storage or another policy.
  """
  @behaviour Spectre.Payload.Store

  @impl true
  def put(bytes, _context, opts) when is_binary(bytes) do
    directory = Keyword.fetch!(opts, :directory)
    reference = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    path = Path.join(directory, reference)

    with :ok <- File.mkdir_p(directory),
         :ok <- File.chmod(directory, 0o700),
         {:ok, file} <- File.open(path, [:write, :binary, :exclusive]) do
      result =
        try do
          with :ok <- File.chmod(path, 0o600),
               :ok <- IO.binwrite(file, bytes),
               :ok <- :file.sync(file),
               do: {:ok, reference}
        after
          File.close(file)
        end

      if match?({:error, _}, result), do: File.rm(path)
      result
    end
  end

  @impl true
  def fetch(reference, _context, opts) when is_binary(reference) do
    if Regex.match?(~r/\A[A-Za-z0-9_-]{32}\z/, reference),
      do: File.read(Path.join(Keyword.fetch!(opts, :directory), reference)),
      else: {:error, :invalid_payload_reference}
  end

  def fetch(_, _, _), do: {:error, :invalid_payload_reference}
end
