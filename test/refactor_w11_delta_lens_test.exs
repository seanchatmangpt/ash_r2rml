# SPDX-FileCopyrightText: 2026 ash_r2rml contributors <https://github.com/seanchatmangpt/ash_r2rml/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshR2RML.RefactorW11DeltaLensTest do
  use ExUnit.Case, async: true

  alias AshR2RML.Mapping.Changeset
  alias AshR2RML.Refusal

  test "a struct passed as options is refused, not read as an empty option map" do
    statements =
      MapSet.new([{"http://schema.org/Person", "http://schema.org/knows", {:iri, "http://schema.org/Thing"}}])

    assert {:error, %Refusal{}} = Changeset.new(statements)
  end

  test "a plain map of options still builds" do
    assert {:ok, %Changeset{add: nil}} = Changeset.new(%{})
  end
end
