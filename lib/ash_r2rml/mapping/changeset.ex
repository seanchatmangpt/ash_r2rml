# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.Mapping.Changeset do
  @moduledoc """
  Structured `add`/`update`/`replace`/`remove` diff between two statement
  snapshots of a rendered mapping.

  Statements are plain `{subject, predicate, object}` tuples of plain terms
  (any comparable Elixir term, typically binaries); each action holds a
  `MapSet` of them. This module makes no `RDF.*` calls: any `Enumerable` of
  3-tuples (a list, a `MapSet`, or an RDF graph struct, which enumerates as
  triples) is accepted as input and normalized to a `MapSet`.

  ## Action semantics

    * `:add` -- statements present in the new snapshot but absent from the old
    * `:remove` -- statements present in the old snapshot but absent from the new
    * `:update` -- statements whose subject+predicate persist but whose object changed
    * `:replace` -- subject-level replacement; mutually exclusive with `:update`
      for the same subject

  `diff/2` is a pure add/remove diff; it never emits `:update` or `:replace`.

  ## Example

      iex> a = [{"s", "p", "o1"}]
      iex> b = [{"s", "p", "o1"}, {"s", "p", "o2"}]
      iex> {:ok, cs} = AshR2RML.Mapping.Changeset.diff(a, b)
      iex> MapSet.to_list(cs.add)
      [{"s", "p", "o2"}]
  """

  alias AshR2RML.Refusal

  defstruct add: nil, update: nil, replace: nil, remove: nil

  @type triple :: {term(), term(), term()}
  @type statements :: MapSet.t(triple())

  @type t :: %__MODULE__{
          add: statements() | nil,
          update: statements() | nil,
          replace: statements() | nil,
          remove: statements() | nil
        }

  @action_fields [:add, :update, :replace, :remove]

  @doc "The changeset action field names, in a fixed, deterministic order."
  @spec action_fields() :: [atom()]
  def action_fields, do: @action_fields

  @doc """
  Builds a changeset from keyword/map options; each of `:add`, `:update`,
  `:replace`, `:remove` is optional (`nil` = no statements). Returns
  `{:error, %Refusal{}}` if validation fails.
  """
  @spec new(keyword() | map()) :: {:ok, t()} | {:error, Refusal.t()}
  def new(opts \\ [])

  def new(opts) when is_map(opts) and not is_struct(opts), do: build(opts)

  def new(opts) when is_list(opts) do
    if Keyword.keyword?(opts), do: build(opts), else: {:error, invalid_input(:options, opts)}
  end

  def new(other), do: {:error, invalid_input(:options, other)}

  defp build(opts) do
    with :ok <- reject_unknown_keys(opts),
         {:ok, add} <- fetch_statements(opts, :add),
         {:ok, update} <- fetch_statements(opts, :update),
         {:ok, replace} <- fetch_statements(opts, :replace),
         {:ok, remove} <- fetch_statements(opts, :remove) do
      validate(%__MODULE__{add: add, update: update, replace: replace, remove: remove})
    end
  end

  defp reject_unknown_keys(opts) do
    keys = if is_list(opts), do: Keyword.keys(opts), else: Map.keys(opts)

    case Enum.reject(keys, &(&1 in @action_fields)) do
      [] ->
        :ok

      unknown ->
        {:error,
         Refusal.new(
           :REFUSED_CHANGESET_CONFLICT,
           :mapping_changeset,
           "Changeset options accept only #{inspect(@action_fields)}",
           %{unknown_keys: Enum.map(unknown, &inspect/1)}
         )}
    end
  end

  defp fetch_statements(opts, key) do
    case get(opts, key) do
      nil ->
        {:ok, nil}

      value ->
        case to_set(value) do
          {:ok, set} -> {:ok, set}
          :error -> {:error, invalid_input(key, value)}
        end
    end
  end

  defp get(opts, key) when is_list(opts), do: Keyword.get(opts, key)
  defp get(opts, key) when is_map(opts), do: Map.get(opts, key)

  # Accepts any enumerable of 3-tuples; anything else is a typed refusal, never a raise.
  defp to_set(%MapSet{} = set), do: if(all_triples?(set), do: {:ok, set}, else: :error)

  defp to_set(value) do
    if Enumerable.impl_for(value) do
      triples = Enum.to_list(value)
      if all_triples?(triples), do: {:ok, MapSet.new(triples)}, else: :error
    else
      :error
    end
  rescue
    _ -> :error
  end

  defp all_triples?(enum), do: Enum.all?(enum, &match?({_, _, _}, &1))

  defp invalid_input(key, value) do
    Refusal.new(
      :REFUSED_CHANGESET_CONFLICT,
      :mapping_changeset,
      "Changeset input #{inspect(key)} must be an enumerable of {s, p, o} tuples or nil",
      %{field: key, got: inspect(value)}
    )
  end

  @doc """
  Validates mutual-exclusion invariants:

    * the same triple must not appear in both `:add` and `:remove`
    * the same subject must not be described in both `:update` and `:replace`
  """
  @spec validate(t()) :: {:ok, t()} | {:error, Refusal.t()}
  def validate(%__MODULE__{} = changeset) do
    with :ok <- validate_no_add_remove_overlap(changeset),
         :ok <- validate_no_update_replace_overlap(changeset) do
      {:ok, changeset}
    end
  end

  defp validate_no_add_remove_overlap(%__MODULE__{add: nil}), do: :ok
  defp validate_no_add_remove_overlap(%__MODULE__{remove: nil}), do: :ok

  defp validate_no_add_remove_overlap(%__MODULE__{add: add, remove: remove}) do
    overlap = MapSet.intersection(add, remove)

    if MapSet.size(overlap) == 0 do
      :ok
    else
      {:error,
       Refusal.new(
         :REFUSED_CHANGESET_CONFLICT,
         :mapping_changeset,
         "Triples present in both :add and :remove",
         %{overlapping_triple_count: MapSet.size(overlap)}
       )}
    end
  end

  defp validate_no_update_replace_overlap(%__MODULE__{update: nil}), do: :ok
  defp validate_no_update_replace_overlap(%__MODULE__{replace: nil}), do: :ok

  defp validate_no_update_replace_overlap(%__MODULE__{update: update, replace: replace}) do
    overlap = MapSet.intersection(subjects(update), subjects(replace))

    if MapSet.size(overlap) == 0 do
      :ok
    else
      {:error,
       Refusal.new(
         :REFUSED_CHANGESET_CONFLICT,
         :mapping_changeset,
         "Subjects present in both :update and :replace",
         %{overlapping_subjects: MapSet.to_list(overlap)}
       )}
    end
  end

  defp subjects(set), do: MapSet.new(set, fn {s, _p, _o} -> s end)

  @doc "Union of every action's statements, regardless of action."
  @spec merged_graph(t()) :: statements()
  def merged_graph(%__MODULE__{} = changeset) do
    @action_fields |> Enum.map(&Map.get(changeset, &1)) |> union_or(MapSet.new())
  end

  defp union_or(sets, empty) do
    case Enum.reject(sets, &is_nil/1) do
      [] -> empty
      [first | rest] -> Enum.reduce(rest, first, &MapSet.union(&2, &1))
    end
  end

  @doc "Statements this changeset would insert: `:add`, `:update` and `:replace`."
  @spec inserts(t()) :: statements()
  def inserts(%__MODULE__{} = changeset) do
    union_or([changeset.add, changeset.update, changeset.replace], MapSet.new())
  end

  @doc "Statements this changeset would remove."
  @spec removals(t()) :: statements()
  def removals(%__MODULE__{remove: nil}), do: MapSet.new()
  def removals(%__MODULE__{remove: remove}), do: remove

  @doc """
  Inverts a changeset: `:add` becomes `:remove` and vice versa; `:update` and
  `:replace` fold into `:remove` (prior state must be supplied by the caller).
  """
  @spec invert(t()) :: t()
  def invert(%__MODULE__{} = changeset) do
    %__MODULE__{
      add: changeset.remove,
      remove: union_or([changeset.add, changeset.update, changeset.replace], nil),
      update: nil,
      replace: nil
    }
  end

  @doc """
  Pure add/remove changeset between two snapshots (any enumerable of
  `{s, p, o}` tuples). Unchanged statements are omitted.
  """
  @spec diff(Enumerable.t(), Enumerable.t()) :: {:ok, t()} | {:error, Refusal.t()}
  def diff(old, new) do
    with {:ok, old_set} <- to_set_or_refusal(:old, old),
         {:ok, new_set} <- to_set_or_refusal(:new, new) do
      added = MapSet.difference(new_set, old_set)
      removed = MapSet.difference(old_set, new_set)

      new(
        add: if(MapSet.size(added) == 0, do: nil, else: added),
        remove: if(MapSet.size(removed) == 0, do: nil, else: removed)
      )
    end
  end

  defp to_set_or_refusal(key, value) do
    case to_set(value) do
      {:ok, set} -> {:ok, set}
      :error -> {:error, invalid_input(key, value)}
    end
  end

  @doc "True if the changeset has no statements in any action."
  @spec empty?(t()) :: boolean()
  def empty?(%__MODULE__{} = changeset) do
    @action_fields
    |> Enum.map(&Map.get(changeset, &1))
    |> Enum.all?(&(is_nil(&1) or Enum.empty?(&1)))
  end
end
