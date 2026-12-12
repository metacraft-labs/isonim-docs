## Tier 1 + Tier 2 dual-target suite for `CliReferenceVM`, `clispec_ingest`,
## and `components/cli_reference` (`nim c -r` and `nim js -r`).

import std/[unittest, strutils, tables, algorithm]
import isonim/testing/mock_dom
import isonim/ssr/escape
import ../../src/core/clispec_ingest
import ../../src/core/cli_reference_vm
import ../../src/components/cli_reference

proc serializeMock(n: MockNode): string =
  if n == nil: return ""
  case n.kind
  of mnkText:
    return escapeHtml(n.text)
  of mnkElement:
    let voidTag = n.tag in ["input", "img", "br", "hr", "meta", "link"]
    var keys: seq[string] = @[]
    for k in n.attributes.keys: keys.add k
    keys.sort()
    result = "<" & n.tag
    for k in keys:
      result.add " " & k & "=\"" & escapeAttr(n.attributes[k]) & "\""
    if voidTag:
      result.add " />"
    else:
      result.add ">"
      for c in n.children:
        result.add serializeMock(c)
      result.add "</" & n.tag & ">"

proc normalizeHtmlAttrs(html: string): string =
  ## Sorts attributes alphabetically within each opening tag so MockRenderer
  ## (`Table[string, string]`) and SSR string output compare canonically byte-for-byte.
  var i = 0
  while i < html.len:
    if html[i] == '<' and i + 1 < html.len and html[i + 1] != '/' and html[i + 1] != '!':
      var j = i + 1
      var inQuote = false
      while j < html.len and (inQuote or html[j] != '>'):
        if html[j] == '"': inQuote = not inQuote
        inc j
      if j < html.len:
        let tagBody = html[i + 1 ..< j]
        let selfClose = tagBody.endsWith("/")
        let inner = (if selfClose: tagBody[0 .. ^2] else: tagBody).strip()
        let sp = inner.find(' ')
        if sp < 0:
          result.add html[i .. j]
        else:
          let tagName = inner[0 ..< sp]
          var attrs: seq[string] = @[]
          var p = sp + 1
          while p < inner.len:
            while p < inner.len and inner[p] == ' ': inc p
            if p >= inner.len: break
            let start = p
            var q = false
            while p < inner.len and (q or inner[p] != ' '):
              if inner[p] == '"': q = not q
              inc p
            attrs.add inner[start ..< p]
          attrs.sort()
          result.add "<" & tagName
          for a in attrs: result.add " " & a
          result.add (if selfClose: " />" else: ">")
        i = j + 1
        continue
    result.add html[i]
    inc i

const
  sampleCliRefJson = """
{
  "schema": "cli-ref/1",
  "program": "ct",
  "version": "1.2.0",
  "summary": "CodeTracer CLI",
  "exitCodes": [
    { "code": 0, "name": "OK", "severity": "success", "meaning": "Success" },
    { "code": 2, "name": "USAGE", "severity": "warning", "meaning": "Bad flags" }
  ],
  "command": {
    "name": "ct",
    "help": "Root command",
    "parameters": [
      {
        "name": "json",
        "kind": "flag",
        "spellings": ["--json"],
        "value": "none",
        "exclusiveGroup": "output-mode",
        "alsoSets": [{ "param": "color", "value": "false" }],
        "help": "JSON output"
      },
      {
        "name": "quiet",
        "kind": "flag",
        "spellings": ["--quiet", "-q"],
        "value": "none",
        "exclusiveGroup": "output-mode",
        "implies": [{ "param": "log-level", "value": "error" }],
        "help": "Quiet mode"
      },
      {
        "name": "out",
        "kind": "flag",
        "spellings": ["--out", "-o"],
        "value": { "mode": "required", "placeholder": "<path>" },
        "env": ["CT_OUT"],
        "help": "Output file"
      },
      {
        "name": "hidden-flag",
        "kind": "flag",
        "spellings": ["--internal-debug"],
        "hidden": true,
        "help": "Internal"
      },
      {
        "name": "old-flag",
        "kind": "flag",
        "spellings": ["--legacy"],
        "deprecated": true,
        "help": "Deprecated"
      }
    ],
    "commands": [
      {
        "name": "record",
        "help": "Record trace",
        "parameters": [
          { "name": "target", "kind": "positional", "position": 0, "required": true, "placeholder": "<bin>" }
        ],
        "examples": [
          { "title": "Record app", "commandSh": "ct record ./app", "output": "ok", "dryRunOutput": "[dry-run] ok" }
        ]
      }
    ]
  }
}
"""

  sampleClispecHelpJson = """
{
  "schema": "clispec-help/1",
  "program": "demo",
  "version": "0.1.0",
  "command": {
    "name": "demo",
    "help": "Demo CLI",
    "parameters": [
      { "name": "empty-def", "kind": "flag", "spellings": ["--empty"], "value": { "mode": "required" }, "default": "" },
      { "name": "null-def", "kind": "flag", "spellings": ["--null"], "value": { "mode": "required" }, "default": null }
    ]
  }
}
"""

  sampleClapJson = """
{
  "name": "cargo-trace",
  "version": "0.5.0",
  "about": "Trace Rust binaries",
  "args": [
    { "id": "release", "long": "release", "short": "r", "help": "Build in release mode" }
  ],
  "subcommands": [
    { "name": "run", "about": "Run and record" }
  ]
}
"""

suite "CliReferenceVM & clispec_ingest (Tier 1 + Tier 2, dual-target)":
  test "clispec-help/1 distinguishes default empty string from null (hasDefault)":
    let r = ingestCliSpec(sampleClispecHelpJson)
    check r.errors.len == 0
    check r.spec.root.params.len == 2
    check r.spec.root.params[0].hasDefault == true
    check r.spec.root.params[0].defaultVal == ""
    check r.spec.root.params[1].hasDefault == false

  test "clap-json/1 ingestion maps args and subcommands":
    let r = ingestCliSpec(sampleClapJson)
    check r.errors.len == 0
    check r.spec.program == "cargo-trace"
    check r.spec.root.subcommands.len == 1
    check r.spec.root.subcommands[0].name == "run"

  test "malformed JSON produces diagnostics without crashing":
    let r = ingestCliSpec("{not valid json")
    check r.errors.len > 0

  test "applyCliOverlay attaches hand-authored examples and exit codes":
    var r = ingestCliSpec(sampleClapJson)
    let oErrs = applyCliOverlay(r.spec, """
    {
      "exitCodes": [{ "code": 42, "name": "CUSTOM", "severity": "error", "meaning": "Custom fail" }],
      "commands": { "run": { "examples": [{ "title": "Quick run", "commandSh": "cargo-trace run" }] } }
    }
    """)
    check oErrs.len == 0
    check r.spec.defaultExitCodes.len == 1
    check r.spec.defaultExitCodes[0].code == 42
    check r.spec.root.subcommands[0].examples.len == 1

  test "injection-safe quoteSh and quotePwsh neutralize command substitution":
    let evil = "$(rm -rf /); `id` 'hi' \"yo\""
    let sh = quoteSh(evil)
    check sh.startsWith("'") and sh.endsWith("'")
    check sh.contains("'\\''")
    let pw = quotePwsh(evil)
    check pw.startsWith("'") and pw.endsWith("'")
    check pw.contains("''")
    let pwMl = quotePwsh("line1\n$(evil) `id`")
    check pwMl.startsWith("\"") and pwMl.endsWith("\"")
    check pwMl.contains("`$") and pwMl.contains("`n") and pwMl.contains("``")

  test "interactive builder detects mutual-exclusion conflicts, resolves them, and computes effects":
    let vm = newCliReferenceVM(ingestCliSpec(sampleCliRefJson))
    let rootAnchor = vm.visibleCommands.val[0].anchorId
    vm.toggleFlagBuilder(rootAnchor, "json")
    let syn1 = liveSynopsisFor(vm, rootAnchor)
    check syn1.effectiveSideEffects.len == 1
    check syn1.effectiveSideEffects[0].message.contains("color=false")
    vm.toggleFlagBuilder(rootAnchor, "quiet")
    let syn2 = liveSynopsisFor(vm, rootAnchor)
    check syn2.conflicts.len == 1
    vm.resolveConflict(rootAnchor, "quiet")
    let syn3 = liveSynopsisFor(vm, rootAnchor)
    check syn3.conflicts.len == 0
    check syn3.effectiveSideEffects.len == 1
    check syn3.effectiveSideEffects[0].message.contains("log-level=error")

  test "PowerShell synopsis emits scoped try/finally env restoration when env vars are set":
    let vm = newCliReferenceVM(ingestCliSpec(sampleCliRefJson))
    let rootAnchor = vm.visibleCommands.val[0].anchorId
    vm.setFlagBuilder(rootAnchor, "out",
      CliBuilderValue(enabled: true, value: "/tmp/a'b.ct", envOverride: true))
    vm.setShell(csdSh)
    let shCmd = liveSynopsisFor(vm, rootAnchor).commandText
    check shCmd.contains("CT_OUT=")
    vm.setShell(csdPwsh)
    let pwCmd = liveSynopsisFor(vm, rootAnchor).commandText
    check pwCmd.contains("$env:CT_OUT =")
    check pwCmd.contains("try {")
    check pwCmd.contains("finally {")

  test "filtering hides hidden params and generates shell completions and anchors":
    let vm = newCliReferenceVM(ingestCliSpec(sampleCliRefJson))
    let cmds = vm.visibleCommands.val
    check cmds.len == 2
    let comps = completionSnippetsFor(vm.spec)
    check comps.len >= 3
    check cliAnchorIds(vm.spec).len >= 2

  test "MockRenderer and SSR string output are byte-for-byte identical":
    let vm = newCliReferenceVM(ingestCliSpec(sampleCliRefJson))
    let r = MockRenderer()
    let tree = renderCliReference[MockRenderer, MockNode](r, vm)
    let mockHtml = serializeMock(tree)
    let ssrHtml = renderCliReferenceHtml(vm)
    check mockHtml == normalizeHtmlAttrs(ssrHtml)
    check ssrHtml.contains("data-ref-kind=\"cli\"")
    check ssrHtml.contains("ct record")
