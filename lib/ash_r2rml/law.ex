# SPDX-FileCopyrightText: 2026 ash_r2rml contributors
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Law do
  @moduledoc """
  Receipt-chain closure over the GraphLaw `canonical` and `law` operations.

  `R_proj = "blake3:" <> hex(blake3(RDFC-1.0(O*)))` is the content-addressed id the engine
  mints for the RDFC-1.0 canonical form of the admitted projection `O*` (the `canonical`
  op; no hashing is re-implemented here). A `law` chain over `O*` *closes* when

    * `states[0] == R_proj`,
    * `receipts[0].parent == R_proj`,
    * and for every transition `i`: `receipts[i].parent == states[i]` and
      `receipts[i].child == states[i + 1]`, with exactly one receipt per transition.

  A chain that does not close is refused with a typed `%AshR2RML.Error{}`:
  `:REFUSED_PROJECTION_DIGEST_MISMATCH` (states[0] / receipts[0].parent differ from `R_proj`,
  or `R_proj` is not a `blake3:<64 hex>` id) and `:REFUSED_CHAIN_OPEN` (broken link, wrong
  receipt count, or undecodable receipts). Engine and authority refusals pass through
  `AshR2RML.Graphlaw` (`:REFUSED_UNAUTHORIZED` and friends).

  All engine calls go through `AshR2RML.Graphlaw.run/3` (typed `GraphlawEx.Capability.Dispatch`).

      iex> id = "blake3:" <> String.duplicate("a", 64)
      iex> AshR2RML.Law.r_proj(id)
      {:ok, id}
      iex> {:error, e} = AshR2RML.Law.r_proj("sha256:abc")
      iex> e.code
      :REFUSED_PROJECTION_DIGEST_MISMATCH
  """

  alias AshR2RML.Error
  alias AshR2RML.Graphlaw
  alias GraphlawEx.Capability.Canonical
  alias GraphlawEx.Capability.Law, as: LawCap
  alias GraphlawEx.Result.Admitted

  @id_format ~r/\A(?:blake3:)[0-9a-f]{64}\z/

  @lease_keys [:signed_lease, :trusted_keys, :max_skew_secs]

  @doc """
  Validates a canonical id as `R_proj` (`"blake3:" <> 64 lowercase hex`).
  """
  @spec r_proj(term()) :: {:ok, String.t()} | {:error, Error.t()}
  def r_proj(id) when is_binary(id) do
    if Regex.match?(@id_format, id),
      do: {:ok, id},
      else: {:error, digest_mismatch("R_proj is not a blake3:<64 hex> id", %{r_proj: id})}
  end

  def r_proj(other),
    do: {:error, digest_mismatch("R_proj is not a binary", %{r_proj: inspect(other)})}

  @doc """
  Mints `R_proj` for `nquads` through the engine `canonical` op.

  Options: `:dialect` (data dialect, sniffed when omitted); remaining engine options
  (`:timeout_ms`) go to `AshR2RML.Graphlaw.request/2`.
  """
  @spec project(String.t(), keyword()) :: {:ok, String.t()} | {:error, Error.t()}
  def project(nquads, opts \\ []) when is_binary(nquads) and is_list(opts) do
    case Graphlaw.run(Canonical.op(), %{"data" => data_spec(nquads, opts)}, engine_opts(opts)) do
      {:ok, %{id: id}} ->
        r_proj(id)

      {:ok, other} ->
        {:error, digest_mismatch("canonical result carries no :id", %{result: inspect(other)})}

      {:error, _} = error ->
        error
    end
  end

  @doc """
  Verifies receipt-chain closure of an admitted `law` result (a `GraphlawEx.Result.Admitted`
  struct or the raw response map) against `r_proj`. Pure: no engine call.
  """
  @spec verify_chain(String.t(), Admitted.t() | map()) ::
          {:ok, Admitted.t()} | {:error, Error.t()}
  def verify_chain(r_proj, %Admitted{} = admitted) do
    with {:ok, r_proj} <- r_proj(r_proj),
         {:ok, states} <- states(admitted),
         :ok <- check_receipts(admitted.receipts),
         :ok <- check_head(r_proj, states, admitted.receipts),
         :ok <- check_links(states, admitted.receipts) do
      {:ok, admitted}
    end
  end

  def verify_chain(r_proj, %{} = response) when not is_struct(response),
    do: verify_chain(r_proj, Admitted.from_map(response))

  @doc """
  Like `verify_chain/2`, additionally requiring exactly `expected` receipts (one per step
  submitted); a truncated reply is refused `:REFUSED_CHAIN_OPEN`.
  """
  @spec verify_chain(String.t(), Admitted.t() | map(), non_neg_integer()) ::
          {:ok, Admitted.t()} | {:error, Error.t()}
  def verify_chain(r_proj, admitted, expected) when is_integer(expected) and expected >= 0 do
    with {:ok, %Admitted{} = checked} <- verify_chain(r_proj, admitted),
         :ok <- check_count(checked.receipts, expected) do
      {:ok, checked}
    end
  end

  @doc """
  Runs a `law` chain of `steps` over `nquads` and returns the admitted result only when its
  receipt chain closes on `R_proj`.

  Lease options (`:lease`, `:signed_lease`, `:trusted_keys`, `:max_skew_secs`) are placed on
  the `law` request; the engine and authority gate decide admission. The default lease policy
  is `:required`: a lease-less chain is refused `:REFUSED_LEASE_REQUIRED`, an insufficient
  lease `:REFUSED_UNAUTHORIZED`. `lease_policy: :required` may be passed to tighten a loosened
  global policy, never to loosen it. `:dialect` and `:timeout_ms` as in
  `project/2`.
  """
  @spec run(String.t(), [map()], keyword()) :: {:ok, Admitted.t()} | {:error, Error.t()}
  def run(nquads, steps, opts \\ []) when is_binary(nquads) and is_list(steps) and is_list(opts) do
    with {:ok, r_proj} <- project(nquads, opts),
         {:ok, admitted} <- Graphlaw.run(LawCap.op(), law_args(nquads, steps, opts), law_opts(opts)) do
      verify_chain(r_proj, admitted, length(steps))
    end
  end

  defp check_count(receipts, expected) when is_list(receipts) and length(receipts) == expected,
    do: :ok

  defp check_count(receipts, expected),
    do:
      {:error,
       chain_open("receipt count does not match step count", %{
         steps: expected,
         receipts: length(receipts)
       })}

  defp check_receipts(receipts) when is_list(receipts) do
    case Enum.find_index(receipts, &(not valid_receipt?(&1))) do
      nil ->
        :ok

      i ->
        {:error,
         chain_open("receipt #{i} is not a receipt with parent and child", %{
           index: i,
           receipt: inspect(Enum.at(receipts, i))
         })}
    end
  end

  defp check_receipts(other),
    do: {:error, chain_open("law result receipts are not a list", %{receipts: inspect(other)})}

  defp valid_receipt?(%{parent: _, child: _}), do: true
  defp valid_receipt?(_), do: false

  defp law_args(nquads, steps, opts), do: %{"data" => data_spec(nquads, opts), "steps" => steps}

  defp data_spec(nquads, opts) do
    case Keyword.get(opts, :dialect) do
      nil -> %{"text" => nquads}
      dialect -> %{"text" => nquads, "dialect" => dialect}
    end
  end

  # The `law` op carries the lease and may only tighten (never loosen) the lease policy to
  # `:required`; the default policy is already `:required`. `canonical` needs no lease.
  defp law_opts(opts), do: Keyword.take(opts, [:timeout_ms, :lease, :lease_policy | @lease_keys])

  defp engine_opts(opts), do: Keyword.take(opts, [:timeout_ms | @lease_keys])

  defp states(%Admitted{states: [_ | _] = states}), do: {:ok, states}

  defp states(%Admitted{states: states}),
    do: {:error, chain_open("law result carries no states", %{states: inspect(states)})}

  defp check_head(r_proj, [head | _], receipts) do
    cond do
      head != r_proj ->
        {:error, digest_mismatch("states[0] does not equal R_proj", %{r_proj: r_proj, states_0: head})}

      match?([%{parent: p} | _] when p != r_proj, receipts) ->
        [%{parent: p} | _] = receipts

        {:error,
         digest_mismatch("receipts[0].parent does not equal R_proj", %{
           r_proj: r_proj,
           receipt_0_parent: p
         })}

      true ->
        :ok
    end
  end

  defp check_links(states, receipts) do
    transitions = Enum.chunk_every(states, 2, 1, :discard)

    if length(transitions) != length(receipts) do
      {:error,
       chain_open("receipt count does not match transition count", %{
         transitions: length(transitions),
         receipts: length(receipts)
       })}
    else
      transitions
      |> Enum.zip(receipts)
      |> Enum.with_index()
      |> Enum.find_value(:ok, fn {{[parent, child], receipt}, i} ->
        if receipt.parent == parent and receipt.child == child do
          nil
        else
          {:error,
           chain_open("receipt #{i} does not link states #{i} -> #{i + 1}", %{
             index: i,
             expected_parent: parent,
             expected_child: child,
             parent: receipt.parent,
             child: receipt.child
           })}
        end
      end)
    end
  end

  defp digest_mismatch(message, details) do
    Error.new(:REFUSED_PROJECTION_DIGEST_MISMATCH,
      message: message,
      hint: "R_proj must be the blake3 id of the RDFC-1.0 canonical form of O*",
      details: details
    )
  end

  defp chain_open(message, details) do
    Error.new(:REFUSED_CHAIN_OPEN,
      message: message,
      hint: "every receipt must link consecutive states, starting at R_proj",
      details: details
    )
  end
end
