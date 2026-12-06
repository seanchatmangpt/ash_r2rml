defmodule AshR2RML.WS5.ElixirFloorTest do
  use ExUnit.Case, async: true

  test "Elixir compatibility floor is 1.18 (graphlaw_ex requires it)" do
    requirement = Mix.Project.config()[:elixir]
    assert requirement == "~> 1.18"
    assert Version.match?("1.18.0", requirement)
    refute Version.match?("1.17.9", requirement)
    assert Version.match?(System.version(), requirement)
  end
end
