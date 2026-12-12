## Reprobuild project file for isonim-docs.
##
## ``just build`` is ``repro build`` and ``just test`` is ``repro test`` over
## the graph below, so every compile and test run takes a lease from the
## host's RunQuota budget. The graph is the Justfile's own test matrix:
## ``docs-test-c``, ``docs-test-js`` and ``docs-smoke`` (what ``just ci-docs``
## and CI run), read from the Justfile and turned into edges line by line (see
## "The Justfile's recipes" below).

import std/strutils
import repro_project_dsl
import repro_dsl_stdlib/foreign_env

# ``buildNimUnittest.build(...)`` compiles a test binary and
# ``edge.testBinary.run(...)`` runs it, keyed on its exit status; Nim's
# ``unittest`` exits non-zero when a check fails.
import ct_test_nim_unittest
import repro_dsl_stdlib/packages/sh as sh

# --- The Justfile's recipes --------------------------------------------------
# ``just test`` has to run at least what the recipes CI runs (``just ci-docs``:
# ``docs-test-c``, ``docs-test-js`` and ``docs-smoke``) run: every suite on the
# backend its line gives it. Rather than keep a second copy of ~130 command
# lines here, the graph reads the three recipes from the ``Justfile``
# (``staticRead`` below) and turns each command line into edges:
#
#   * ``nim c -r [--hints:off] [--out:O|-o:O] [--nimcache:N] [-d:D]...
#     <source>``: a ``buildNimUnittest`` build edge and an execute edge that
#     runs the binary;
#   * ``nim js -r [--hints:off] [--out:O|-o:O] [--nimcache:N] [-d:D]...
#     <source>``: a ``nim.js`` build edge with ``-d:nodejs`` (``-r`` implies
#     it) and a ``node`` execute edge;
#   * ``nim c -r [options] <source> <arg>...``: a program the recipe runs
#     with arguments, for what it writes (``build_hydration_sites`` writes the
#     static sites the hydration suites read). A ``buildNimUnittest`` build
#     edge and an uncached shell edge that runs the binary with the line's
#     arguments as written, so it writes where the recipe's line writes. A
#     recipe runs its lines in order, so every later line of the same recipe
#     may read what it wrote: their execute edges run after it;
#   * any other line (the compile-only smoke checks, ``nim c|js
#     --compileOnly``): a shell edge that runs the line as written.
#
# A ``nim`` line with an option this table does not list, a line that
# continues onto the next, or a ``{{...}}`` other than ``{{rq}}`` stops the
# evaluation with the line it could not model: a new line in any of the three
# recipes is either modelled exactly or refused, never dropped.
#
# Each edge's output is its own (``build/just/<name>__<recipe>``, its own
# nimcache), not the path the recipe's line writes, because the graph runs the
# lines in parallel and two of them (a suite's C and JS legs) would otherwise
# write next to the same source.
type
  JustLegKind = enum
    jlNimC      ## ``nim c -r``: build + run
    jlNimJs     ## ``nim js -r``: build + ``node``
    jlShell     ## anything else, run as written
  JustLeg = object
    recipe: string        ## the recipe the line belongs to
    line: string          ## the command line, ``{{rq}} `` removed
    kind: JustLegKind
    source: string        ## the ``.nim`` source (``nim`` legs)
    defines: seq[string]  ## the line's own ``-d:`` defines (``nim`` legs)
    args: seq[string]     ## what follows the source: the program's arguments
    name: string          ## unique per recipe: names the edges and binaries
    tailwind: bool        ## the recipe depends on ``tailwind-bootstrap``

const justTestRecipes = ["docs-test-c", "docs-test-js", "docs-smoke"]

proc stemOf(path: string): string =
  ## ``tests/docs/t_x.nim`` -> ``t_x``.
  result = path
  let slash = result.rfind('/')
  if slash >= 0: result = result[slash + 1 .. ^1]
  let dot = result.rfind('.')
  if dot > 0: result = result[0 ..< dot]

proc justRecipeHeader(justfile, recipe: string): string =
  ## The ``recipe: deps...`` line of ``recipe``.
  for raw in justfile.splitLines:
    if raw.startsWith(recipe & ":") and
        (raw.len == recipe.len + 1 or raw[recipe.len + 1] != '='):
      return raw

proc justRecipeLines(justfile, recipe: string): seq[string] =
  ## The command lines of ``recipe``: its indented body, without comments,
  ## blank lines, a leading ``@``/``-`` or the ``{{rq}}`` bridge prefix.
  var inBody = false
  var found = false
  for raw in justfile.splitLines:
    if raw.len > 0 and raw[0] notin {' ', '\t'}:
      if inBody: break
      if raw.startsWith(recipe & ":") or raw.startsWith(recipe & " "):
        let colon = raw.find(':')
        if colon > 0 and raw[0 ..< colon].strip == recipe and
            (colon + 1 >= raw.len or raw[colon + 1] != '='):
          inBody = true
          found = true
      continue
    if not inBody: continue
    var line = raw.strip
    if line.len == 0 or line.startsWith("#"): continue
    while line.len > 0 and line[0] in {'@', '-'}: line = line[1 .. ^1]
    line = line.replace("{{rq}} ", "")
    doAssert "{{" notin line, "repro.nim cannot expand the Justfile " &
      "interpolation in this `" & recipe & "` line: " & line
    doAssert not line.endsWith("\\"), "repro.nim models one command per " &
      "line; this `" & recipe & "` line continues onto the next: " & line
    result.add line
  doAssert found and result.len > 0,
    "the Justfile has no `" & recipe & ":` recipe with command lines"

proc isShellCompound(line: string): bool =
  for op in ["&&", "||", "|", ";", ">", "<", "$(", "`"]:
    if op in line: return true

proc parseNimLeg(recipe, line: string): JustLeg =
  ## A ``nim c -r`` / ``nim js -r`` line. The options it may carry are the
  ## ones the edges reproduce: ``--hints:off`` (every edge passes it),
  ## ``--out:`` / ``-o:`` (it names the leg), ``--nimcache:`` (each edge
  ## names its own) and ``-d:`` (passed to the leg's build edge). The first
  ## word ending in ``.nim`` is the source; the words after it are the
  ## arguments ``-r`` runs the program with (only ``nim c`` lines may have
  ## them: ``node`` runs a JS leg's bundle with none).
  let words = line.splitWhitespace
  var src = -1
  for i in 2 ..< words.len:
    if words[i].endsWith(".nim"):
      src = i
      break
  doAssert src > 0, "repro.nim expects a .nim source in this `" & recipe &
    "` line: " & line
  result = JustLeg(recipe: recipe, line: line, source: words[src],
    args: words[src + 1 .. ^1],
    kind: if words[1] == "c": jlNimC else: jlNimJs)
  doAssert result.args.len == 0 or result.kind == jlNimC, "repro.nim runs " &
    "a `nim js -r` bundle with no arguments; this `" & recipe & "` line " &
    "passes some: " & line
  var run = false
  var output = ""
  for w in words[2 ..< src]:
    if w == "-r": run = true
    elif w == "--hints:off": discard
    elif w.startsWith("--out:"): output = w["--out:".len .. ^1]
    elif w.startsWith("-o:"): output = w["-o:".len .. ^1]
    elif w.startsWith("--nimcache:"): discard
    elif w.startsWith("-d:") and w.len > "-d:".len:
      result.defines.add w["-d:".len .. ^1]
    else:
      doAssert false, "repro.nim does not model the option `" & w &
        "` of this `" & recipe & "` line (add it to parseNimLeg): " & line
  doAssert run, "repro.nim models `nim c` / `nim js` lines of `" & recipe &
    "` only with -r (build and run), or with --compileOnly: " & line
  result.name = if output.len > 0: stemOf(output) else: stemOf(result.source)

proc parseJustLegs(justfile: string): seq[JustLeg] =
  for recipe in justTestRecipes:
    var names: seq[string] = @[]
    let tailwind = "tailwind-bootstrap" in
      justRecipeHeader(justfile, recipe).splitWhitespace
    for line in justRecipeLines(justfile, recipe):
      let words = line.splitWhitespace
      var leg: JustLeg
      if not isShellCompound(line) and words.len >= 3 and words[0] == "nim" and
          words[1] in ["c", "js"] and "--compileOnly" notin words:
        leg = parseNimLeg(recipe, line)
      else:
        # Named after the source (the last word), the backend and its place
        # in the recipe.
        leg = JustLeg(recipe: recipe, line: line, kind: jlShell,
          name: stemOf(words[^1]) & (if words.len > 1: "_" & words[1] else: "") &
            "_line" & $(names.len + 1))
      doAssert leg.name notin names, "two `" & recipe & "` lines would build " &
        "the same graph output `" & leg.name & "`; give one an explicit " &
        "--out: (" & line & ")"
      leg.tailwind = tailwind
      names.add leg.name
      result.add leg

const justTestLegs = parseJustLegs(staticRead("Justfile"))

package isonimdocsEnvironment:
  # The sibling checkouts this repository compiles against. Nothing in this
  # recipe builds them: the edges below run `nim c` / `nim js` with the
  # siblings' sources on Nim's `--path` by relative location, exactly as the
  # `config.nims` files do for a direct `nim` (`../isonim/src` and the
  # chronicles / serialization trees vendored under it, `../nim-everywhere/src`,
  # `../nim-faststreams`, `../nim-stew`; `site/config.nims` adds
  # `codetracer-design-system/nim`, and the site and its design editor read
  # that repository's DTCG token files; `site/design/config.nims` adds the
  # isonim editor's streaming-preview import chain: `isonim-render-serve/src`,
  # `nim-acp/src`, `nim-agent-harbor/src` and `nim-agents/src`). CI clones
  # each one beside the checkout (.github/sibling-repos) through
  # metacraft-github-actions' clone-siblings, which takes the revision from
  # the committed repro.lock and refuses a sibling the lock does not pin.
  #
  # repro.lock records only the dependencies this file declares, so each
  # sibling is named here. They are `pinned:`, not `uses:`: the edges read
  # their sources in place, so each needs one pin in the lock and nothing
  # more. `uses:` would compile each sibling's recipe and copy its own
  # dependency closure into this lock.
  #
  # tests/test_config_siblings_are_pinned.sh (`just test-siblings`) reads
  # Nim's search path from every config.nims and fails on a sibling missing
  # here, from repro.lock or from .github/sibling-repos.
  pinned:
    "isonim"
    "nim-everywhere"
    "nim-faststreams"
    "nim-stew"
    "codetracer-design-system"
    "isonim-render-serve"
    "nim-acp"
    "nim-agent-harbor"
    "nim-agents"

  devEnv:
    useFlakeDevShell()

  # The flake dev shell puts the tools on PATH; the path-mode resolver finds
  # them there.
  defaultToolProvisioning "path"

  uses:
    # `nim` compiles every suite (C and JS backends); `gcc` is the C
    # back-end `nim c` runs; `node` runs the JS suites.
    "nim >=2.0"
    "gcc >=12"
    "node >=20"
    # A shell edge gets exactly this package's `uses:` tools on its PATH. The
    # smoke edges run `nim`, and `src/core/content_embed.nim` lists a content
    # directory at compile time with `find` (`staticExec`).
    "find"

  build:
    # What `config.nims` puts on every direct compile, given to the edges
    # explicitly: the sibling source roots and the three chronicles defines.
    const docsPaths = @[
      "../isonim/src",
      "../nim-everywhere/src",
      "../nim-faststreams",
      "../nim-stew",
      "../isonim/vendor/chronicles",
      "../isonim/vendor/serialization",
      "../isonim/vendor/json_serialization",
    ]
    const docsDefines = @[
      "chronicles_sinks=textlines[stderr]",
      "chronicles_runtime_filtering=on",
      "chronicles_log_level=TRACE",
    ]
    # isonim's `ui` DSL reads the Tailwind map at compile time
    # (`isonim/dsl/tailwind`), from isonim's own `build/`. isonim's
    # `build-tailwind` writes it; the Justfile's `tailwind-bootstrap` runs that
    # recipe before `repro build` / `repro test`, as it did before every
    # direct JS compile. Each compile that reads it declares it, so a new map
    # rebuilds them; the monitor records the C compiles' reads of it, when it
    # exists, as it records every other file they read.
    const tailwindMap = "../isonim/build/tailwind-styles.json"

    var buildActions: seq[BuildActionDef] = @[]
    var testActions: seq[BuildActionDef] = @[]
    var recipeActions: seq[seq[BuildActionDef]] = @[]
    for _ in justTestRecipes: recipeActions.add newSeq[BuildActionDef]()

    # The program lines of each recipe that ran so far (``nim c -r <source>
    # <arg>...``): the recipe's later lines may read what they wrote, so
    # their execute edges run after them.
    var producers: seq[seq[BuildActionDef]] = @[]
    for _ in justTestRecipes: producers.add newSeq[BuildActionDef]()

    for leg in justTestLegs:
      let slot = justTestRecipes.find(leg.recipe)
      let tag = leg.recipe.replace("-", "_")
      let earlier = producers[slot]
      case leg.kind
      of jlNimC:
        let binary = "build/just/" & leg.name & "__" & tag
        let edge = buildNimUnittest.build(
          source = leg.source,
          binary = binary,
          defines = docsDefines & leg.defines, paths = docsPaths,
          actionId = "isonim_docs." & tag & "_build." & leg.name,
          extraInputs = @["src"])
        buildActions.add edge.action
        # A C suite of a recipe that depends on `tailwind-bootstrap` may
        # compile a client entry with `nim js` itself
        # (test_client_bundle_has_no_source_paths), which reads the map.
        let runInputs = if leg.tailwind: @[tailwindMap] else: newSeq[string]()
        if leg.args.len == 0:
          let run = edge.testBinary.run(
            actionId = "isonim_docs." & tag & "." & leg.name,
            after = earlier, extraInputs = runInputs,
            registerImplicitName = false)
          testActions.add run
          recipeActions[slot].add run
        else:
          # A program run for what it writes, with the line's arguments as
          # written, so it writes where the recipe's line does. Not cached:
          # what it writes is read by the recipe's later lines, and no edge
          # declares it as an output.
          let run = sh.shell(
            command = binary & " " & leg.args.join(" "),
            cacheable = false, after = earlier & @[edge.action],
            actionId = "isonim_docs." & tag & "." & leg.name,
            extraInputs = @[binary] & runInputs)
          testActions.add run
          recipeActions[slot].add run
          producers[slot].add run
      of jlNimJs:
        let jsOut = "build/just/" & leg.name & "__" & tag & ".js"
        let compile = nim.js(
          source = leg.source, output = jsOut,
          defines = docsDefines & @["nodejs"] & leg.defines, paths = docsPaths,
          hintsOff = true,
          actionId = "isonim_docs." & tag & "_build." & leg.name,
          extraInputs = @["src", tailwindMap])
        buildActions.add compile
        let run = node(args = @[jsOut],
          actionId = "isonim_docs." & tag & "." & leg.name,
          after = @[compile] & earlier, extraInputs = @[jsOut])
        testActions.add run
        recipeActions[slot].add run
      of jlShell:
        # Run as written, in the checkout, through `config.nims` as a direct
        # `nim` is. Not cached: it writes its intermediates where
        # `config.nims` puts them (`.nimcache/`), which no edge declares as an
        # output.
        let run = sh.shell(command = leg.line, cacheable = false,
          actionId = "isonim_docs." & tag & "." & leg.name,
          after = earlier,
          extraInputs = (if " js " in leg.line: @["src", tailwindMap]
                         else: @["src"]))
        testActions.add run
        recipeActions[slot].add run

    for i, recipe in justTestRecipes:
      discard collect(recipe, recipeActions[i])
    discard collect("test-builds", buildActions)
    discard collect("test", testActions)
