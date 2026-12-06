# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

# SPARQL value types: Query (admission), Observation (evidence) and Result
# (bounds + hashing). Execution lives in sparql/local.ex (AshR2RML.SPARQL.Local),
# result decoding in sparql/graphlaw_result.ex (AshR2RML.SPARQL.GraphlawResult).

defmodule AshR2RML.SPARQL.Query do
  @moduledoc """
  Admitted SPARQL query identity.

  Admission is lexical: the query form (`SELECT`, `ASK`, `CONSTRUCT`, `DESCRIBE`) is read
  after stripping comments and the `PREFIX`/`BASE` prologue
  (`AshR2RML.SPARQL.GraphlawResult.form_of/1`). Syntax and feature errors are found by the
  GraphLaw engine at execution time and surface as typed refusals there. The receipt
  identity covers the exact lexical query supplied by the caller; it is not a claim of
  canonical SPARQL algebra equivalence. Text with no recognizable query form is
  `:REFUSED_UNSUPPORTED_SPARQL_FEATURE`, an unreadable file is `:REFUSED_READ_FAILED`.

  ## Examples

      iex> {:ok, q} = AshR2RML.SPARQL.Query.admit("PREFIX a: <urn:uuid:1>\\nASK { ?s ?p ?o }")
      iex> q.form
      :ask
      iex> {:error, r} = AshR2RML.SPARQL.Query.admit("INSERT DATA { }")
      iex> r.code
      :REFUSED_UNSUPPORTED_SPARQL_FEATURE
  """

  alias AshR2RML.Refusal
  alias AshR2RML.SPARQL.GraphlawResult

  @default_max_bytes 1024 * 1024

  @enforce_keys [:source, :form, :sha256]
  defstruct [:source, :form, :sha256]

  @type t :: %__MODULE__{
          source: String.t(),
          form: atom(),
          sha256: String.t()
        }

  @doc """
  Reads a SPARQL query from `file_path` and admits it.

  An unreadable file returns `:REFUSED_READ_FAILED` with the path in
  the evidence.
  """
  @spec load_file(String.t(), keyword()) :: {:ok, t()} | {:error, Refusal.t()}
  def load_file(file_path, opts \\ []) when is_binary(file_path) do
    max_bytes = Keyword.get(opts, :max_bytes, @default_max_bytes)
    expanded = Path.expand(file_path)
    root = opts |> Keyword.get_lazy(:root, fn -> Path.dirname(expanded) end) |> Path.expand()

    with :ok <- check_max_bytes(max_bytes),
         :ok <- check_confined(expanded, root),
         :ok <- check_no_symlinks(expanded, root),
         {:ok, %File.Stat{type: :regular, size: size}} <- lstat(expanded),
         :ok <- check_size(expanded, size, max_bytes),
         {:ok, content} <- read_bounded(expanded, max_bytes) do
      admit(content)
    else
      {:ok, %File.Stat{}} ->
        {:error,
         Refusal.new(:REFUSED_READ_FAILED, :sparql_query, "SPARQL path is not a regular file", %{
           path: rel(expanded, root)
         })}

      {:error, %Refusal{}} = refused ->
        refused

      {:error, reason} ->
        {:error,
         Refusal.new(
           :REFUSED_READ_FAILED,
           :sparql_query,
           "failed to read SPARQL file from disk: #{inspect(reason)}",
           %{path: rel(expanded, root)}
         )}
    end
  end

  defp check_max_bytes(n) when is_integer(n) and n > 0, do: :ok

  defp check_max_bytes(n) do
    {:error,
     Refusal.new(:REFUSED_RESOURCE_BOUND, :sparql_query, "SPARQL max_bytes must be a positive integer", %{
       max_bytes: inspect(n)
     })}
  end

  defp inside?(path, root), do: path == root or String.starts_with?(path, root <> "/")

  defp rel(path, root) do
    if inside?(path, root), do: Path.relative_to(path, root), else: Path.basename(path)
  end

  defp check_confined(path, root) do
    if path != root and inside?(path, root) do
      :ok
    else
      {:error,
       Refusal.new(:REFUSED_READ_FAILED, :sparql_query, "SPARQL path escapes the allowed root", %{
         reason: "path_escape",
         path: Path.basename(path)
       })}
    end
  end

  # Every component from root down to the file must be a non-symlink.
  defp check_no_symlinks(path, root) do
    parts = path |> Path.relative_to(root) |> Path.split()

    parts
    |> Enum.scan(root, &Path.join(&2, &1))
    |> Enum.find(fn p ->
      match?({:ok, %File.Stat{type: :symlink}}, File.lstat(p))
    end)
    |> case do
      nil ->
        :ok

      link ->
        {:error,
         Refusal.new(:REFUSED_READ_FAILED, :sparql_query, "SPARQL path contains a symlink", %{
           reason: "symlink",
           path: rel(link, root)
         })}
    end
  end

  defp lstat(path), do: File.lstat(path)

  defp read_bounded(path, max_bytes) do
    case File.open(path, [:read, :binary]) do
      {:ok, io} ->
        try do
          case IO.binread(io, max_bytes + 1) do
            data when is_binary(data) and byte_size(data) <= max_bytes ->
              {:ok, data}

            data when is_binary(data) ->
              check_size(path, byte_size(data), max_bytes)

            :eof ->
              {:ok, ""}

            {:error, _} = error ->
              error
          end
        after
          File.close(io)
        end

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Admits query text or an already admitted `t()`.

  The identity (`sha256`) covers the exact lexical query text. Text with no
  `SELECT`/`ASK`/`CONSTRUCT`/`DESCRIBE` form returns `:REFUSED_UNSUPPORTED_SPARQL_FEATURE`;
  any other input shape returns `:REFUSED_UNPROVEN_EQUIVALENCE`.
  """
  @spec admit(t() | String.t()) :: {:ok, t()} | {:error, Refusal.t()}
  def admit(%__MODULE__{} = admitted), do: {:ok, admitted}

  def admit(source) when is_binary(source) do
    case GraphlawResult.form_of(source) do
      nil ->
        {:error,
         Refusal.new(
           :REFUSED_UNSUPPORTED_SPARQL_FEATURE,
           :sparql_query,
           "query has no SELECT, ASK, CONSTRUCT or DESCRIBE form",
           %{reason: "no_query_form"}
         )}

      form ->
        {:ok, %__MODULE__{source: source, form: form, sha256: sha256(source)}}
    end
  end

  def admit(other) do
    {:error,
     Refusal.new(
       :REFUSED_UNPROVEN_EQUIVALENCE,
       :sparql_query,
       "expected SPARQL query text",
       %{got: inspect(other)}
     )}
  end

  defp check_size(_path, size, max_bytes) when is_integer(max_bytes) and max_bytes > 0 and size <= max_bytes,
    do: :ok

  defp check_size(path, size, max_bytes) do
    {:error,
     Refusal.new(
       :REFUSED_RESOURCE_BOUND,
       :sparql_query,
       "SPARQL file exceeds the max_bytes bound",
       %{path: Path.basename(path), bytes: size, max_bytes: inspect(max_bytes)}
     )}
  end

  defp sha256(value), do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end

defmodule AshR2RML.SPARQL.Observation do
  @moduledoc "Evidence-bounded observation from one SPARQL execution (strategy `:graphlaw`)."

  @enforce_keys [:strategy, :query_sha256, :query_form, :status, :standing, :evidence_kind, :rows]
  defstruct [
    :strategy,
    :query_sha256,
    :query_form,
    :status,
    :standing,
    :evidence_kind,
    :result_kind,
    :result_sha256,
    rows: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          strategy: :graphlaw,
          query_sha256: String.t(),
          query_form: atom(),
          status: atom(),
          standing: atom(),
          evidence_kind: atom(),
          result_kind: atom() | nil,
          result_sha256: String.t() | nil,
          rows: list(),
          metadata: map()
        }
end

defmodule AshR2RML.SPARQL.Result do
  @moduledoc "Row bounds and deterministic hashing for SPARQL parity rows."

  alias AshR2RML.Refusal

  @default_max_rows 100_000

  @doc "Default row bound applied to local results."
  @spec default_max_rows() :: pos_integer()
  def default_max_rows, do: @default_max_rows

  @doc """
  Fails closed with `:REFUSED_RESOURCE_BOUND` when `rows` exceeds `max_rows`, or when
  `max_rows` is not a positive integer. Non-`{:ok, _, _}` input passes through unchanged.
  """
  @spec bound({:ok, atom(), list()} | term(), term(), term()) :: term()
  def bound({:ok, _kind, rows} = ok, subject, max_rows)
      when is_integer(max_rows) and max_rows > 0 do
    if length(rows) > max_rows do
      {:error,
       Refusal.new(
         :REFUSED_RESOURCE_BOUND,
         subject,
         "SPARQL result exceeds the max_rows bound",
         %{max_rows: max_rows, rows: length(rows)}
       )}
    else
      ok
    end
  end

  # An invalid bound must never silently disable the bound (fail closed).
  def bound({:ok, _kind, _rows}, subject, max_rows) do
    {:error,
     Refusal.new(
       :REFUSED_RESOURCE_BOUND,
       subject,
       "SPARQL max_rows must be a positive integer",
       %{max_rows: inspect(max_rows)}
     )}
  end

  def bound(other, _subject, _max_rows), do: other

  @doc "SHA-256 (lowercase hex) over the multiset-normalized rows; row order does not matter."
  @spec hash_rows(list()) :: String.t()
  def hash_rows(rows) do
    rows
    |> AshR2RML.Parity.normalize_multiset()
    |> :erlang.term_to_binary([:deterministic])
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
