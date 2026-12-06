defmodule AshR2RML.W344ConfinementTest do
  use ExUnit.Case, async: true

  alias AshR2RML.MaterializationBound
  alias AshR2RML.OBDA.Worker
  alias AshR2RML.SPARQL.Query

  @q "ASK { ?s ?p ?o }"

  setup do
    dir = Path.join(System.tmp_dir!(), "w344-#{System.unique_integer([:positive])}")
    root = Path.join(dir, "root")
    outside = Path.join(dir, "outside")
    File.mkdir_p!(root)
    File.mkdir_p!(outside)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, root: root, outside: outside}
  end

  test "reads a regular file inside root", %{root: root} do
    f = Path.join(root, "q.rq")
    File.write!(f, @q)
    assert {:ok, %Query{form: :ask}} = Query.load_file(f, root: root)
  end

  test "refuses a path outside root without echoing its directory", %{root: root, outside: out} do
    f = Path.join(out, "secret.rq")
    File.write!(f, @q)
    assert {:error, r} = Query.load_file(f, root: root)
    assert r.code == :REFUSED_READ_FAILED
    refute inspect(r) =~ out
  end

  test "refuses dot-dot traversal", %{root: root, outside: out} do
    File.write!(Path.join(out, "t.rq"), @q)
    assert {:error, _} = Query.load_file(Path.join([root, "..", "outside", "t.rq"]), root: root)
  end

  test "refuses a symlink inside root pointing outside", %{root: root, outside: out} do
    target = Path.join(out, "t.rq")
    File.write!(target, @q)
    link = Path.join(root, "link.rq")
    :ok = File.ln_s(target, link)
    assert {:error, r} = Query.load_file(link, root: root)
    assert inspect(r) =~ "symlink"
    refute inspect(r) =~ out
  end

  test "refuses an oversized file", %{root: root} do
    f = Path.join(root, "big.rq")
    File.write!(f, String.duplicate("a", 100))
    assert {:error, r} = Query.load_file(f, root: root, max_bytes: 10)
    assert r.code == :REFUSED_RESOURCE_BOUND
  end

  test "worker clamps an absurd heap option and still runs" do
    assert {:ok, 2} = Worker.run(fn -> 1 + 1 end, max_heap_words: 1_000_000_000_000, timeout_ms: 999_999_999)
    assert Worker.limits(max_heap_words: 1_000_000_000_000).max_heap_words <= 100_000_000
    assert Worker.limits(timeout_ms: 999_999_999).timeout_ms <= 300_000
  end

  test "max_concurrent never exceeds the hard ceiling" do
    prev = Application.get_env(:ash_r2rml, :max_obda_workers)
    Application.put_env(:ash_r2rml, :max_obda_workers, 1_000_000)
    on_exit(fn -> restore(prev) end)
    assert Worker.max_concurrent() <= 64
  end

  defp restore(nil), do: Application.delete_env(:ash_r2rml, :max_obda_workers)
  defp restore(v), do: Application.put_env(:ash_r2rml, :max_obda_workers, v)

  test ":infinity is refused-by-default and honoured only with unsafe: true" do
    term = for i <- 1..50, do: i
    assert {:error, r} = MaterializationBound.check(:t, "x", 5, term, max: :infinity, max_bytes: 1)
    assert r.code == :REFUSED_RESOURCE_BOUND

    assert :ok =
             MaterializationBound.check(:t, "x", 5, term,
               max: :infinity,
               max_bytes: :infinity,
               unsafe: true
             )
  end
end
