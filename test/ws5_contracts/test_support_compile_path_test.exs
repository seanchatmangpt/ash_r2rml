defmodule AshR2RML.WS5.TestSupportCompilePathTest do
  use ExUnit.Case, async: true

  # Behavioral assertion (not a source-literal match): whatever FMAM_POPCORN selects for the
  # lib paths, the :test compile paths must cover both `lib` and `test/support`, read from
  # what the mix project itself exposes.
  test "test environment compiles support modules" do
    paths = Mix.Project.config()[:elixirc_paths]

    assert Enum.any?(paths, &(&1 == "lib" or String.starts_with?(&1, "lib/"))),
           "lib must be on the :test elixirc paths, got: #{inspect(paths)}"

    assert Enum.any?(paths, &(&1 == "test/support" or String.starts_with?(&1, "test/support/"))),
           "test/support must be on the :test elixirc paths, got: #{inspect(paths)}"
  end
end
