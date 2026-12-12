## Tier 1 + Tier 2 dual-target suite for multi-language `SymbolReferenceVM`
## (Nim, Rust rustdoc JSON, TypeDoc, Python griffe, C/C++ sym-cpp/1),
## hyperlinked SignatureTokens, `safeDocUrl`, `scoreSymbolQuery`, overload
## clustering, and `components/symbol_reference` (`nim c -r` and `nim js -r`).

import std/[unittest, strutils, tables, algorithm]
import isonim/testing/mock_dom
import isonim/ssr/escape
import ../../src/core/url_safety
import ../../src/core/symbol_ir
import ../../src/core/symbol_ingest
import ../../src/core/symbol_reference_vm
import ../../src/components/symbol_reference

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
  sampleNimSrc = """
## Vector math module with `Vec2` and `dot`.

type
  Vec2* = object  ## 2D float vector.
    x*: float
    y*: float

proc dot*(a, b: Vec2): float {.noSideEffect.} =
  ## Computes the dot product of `a` and `b`.
  a.x * b.x + a.y * b.y

proc dot*(a: Vec2; scale: float): Vec2 =
  ## Scales `a` uniformly by `scale`.
  Vec2(x: a.x * scale, y: a.y * scale)
"""

  sampleRustdocValid = """
{
  "format_version": 42,
  "root": "0",
  "index": {
    "0": { "id": "0", "name": "demo_crate", "docs": "Demo crate", "inner": { "module": { "items": ["1"] } } },
    "1": { "id": "1", "name": "compute", "docs": "Computes value", "inner": { "function": { "decl": { "inputs": [["x", { "primitive": "usize" }]], "output": { "primitive": "bool" } } } } }
  }
}
"""

  sampleRustdocOutOfRange = """
{ "format_version": 99, "root": "0", "index": {} }
"""

  sampleTypeDoc = """
{
  "schemaVersion": "2.0",
  "name": "client-sdk",
  "children": [
    {
      "id": 1,
      "name": "connect",
      "kind": 64,
      "signatures": [
        {
          "name": "connect",
          "comment": { "summary": [{ "text": "Opens a connection" }] },
          "parameters": [{ "name": "url", "type": { "type": "intrinsic", "name": "string" } }],
          "type": { "type": "intrinsic", "name": "void" }
        }
      ]
    }
  ]
}
"""

  samplePythonGriffe = """
{
  "name": "tracer",
  "kind": "module",
  "docstring": { "value": "Python tracer SDK." },
  "members": {
    "replay": {
      "name": "replay",
      "kind": "function",
      "parameters": [{ "name": "path", "annotation": "str" }],
      "returns": "int",
      "docstring": { "value": "Replays a trace." }
    }
  }
}
"""

  sampleCppJson = """
{
  "schema": "sym-cpp/1",
  "module": "ct_core",
  "symbols": [
    {
      "name": "step_back",
      "kind": "function",
      "signature": "int step_back(int steps)",
      "params": [{ "name": "steps", "type": "int", "default": "1" }],
      "returns": "int",
      "docstring": "Rewinds by `steps`."
    }
  ]
}
"""

suite "Upgraded SymbolReferenceVM multi-language & safety (Tier 1 + Tier 2, dual-target)":
  test "safeDocUrl allows safe schemes and blocks javascript:/data:/vbscript:/protocol-relative":
    check safeDocUrl("https://example.com/a") == "https://example.com/a"
    check safeDocUrl("/library/#vec2") == "/library/#vec2"
    check safeDocUrl("#dot") == "#dot"
    check safeDocUrl("javascript:alert(1)") == ""
    check safeDocUrl("data:text/html,<script>") == ""
    check safeDocUrl("vbscript:msgbox(1)") == ""
    check safeDocUrl("//evil.example/x") == ""

  test "Nim ingestion resolves hyperlinked type tokens, clusters overloads, and scores kind & type queries":
    var ingest = ingestSymbolArtifact(sampleNimSrc, "vec.nim")
    check ingest.errors.len == 0
    var symIdx = initTable[string, string]()
    symIdx["Vec2"] = "#vec2"
    symIdx["Evil"] = "javascript:alert(1)"
    resolveSignatureLinks(ingest.module, symIdx)

    var mentions = initTable[string, seq[SymbolMention]]()
    mentions["/library#sym-Vec2"] = @[SymbolMention(pageTitle: "Guide", routePath: "/")]
    let vm = newSymbolReferenceVM(ingest, "Vector Math",
      mentions = mentions,
      routePath = "/library")
    let groups = vm.navGroups.val
    check groups.len >= 2
    # dot has 2 overloads -> clustered cleanly as Vec2.dot
    var foundDotCluster = false
    for g in groups:
      for cl in g.clusters:
        if cl.displayName == "Vec2.dot":
          check cl.overloadCount == 2
          foundDotCluster = true
    check foundDotCluster

    # Kind-prefix & type-signature search
    vm.searchQuery.val = "Vec2 -> float"
    let matched = vm.visibleSymbols.val
    check matched.len >= 1
    check matched[0].displayName == "Vec2.dot"

    vm.searchQuery.val = "type:Vec2"
    check vm.visibleSymbols.val.len == 1
    check vm.visibleSymbols.val[0].displayName == "Vec2"

  test "Rust rustdoc v42 succeeds and out-of-range v99 emits explicit diagnostic":
    let ok = ingestSymbolArtifact(sampleRustdocValid, "demo.rustdoc.json")
    check ok.errors.len == 0
    check ok.module.lang == slRust
    check ok.module.symbols.len == 1
    let bad = ingestSymbolArtifact(sampleRustdocOutOfRange, "future.rustdoc.json")
    check bad.errors.len > 0

  test "TypeDoc, Python griffe, and C++ sym-cpp/1 ingest cleanly":
    let td = ingestSymbolArtifact(sampleTypeDoc, "sdk.typedoc.json")
    check td.errors.len == 0 and td.module.lang == slTypeScript and td.module.symbols.len == 1
    let py = ingestSymbolArtifact(samplePythonGriffe, "tracer.griffe.json")
    check py.errors.len == 0 and py.module.lang == slPython and py.module.symbols.len == 1
    let cpp = ingestSymbolArtifact(sampleCppJson, "ct_core.cpp.json")
    check cpp.errors.len == 0 and cpp.module.lang == slCpp and cpp.module.symbols.len == 1

  test "MockRenderer and SSR string output are byte-for-byte identical with inline code & overload pills":
    var ingest = ingestSymbolArtifact(sampleNimSrc, "vec.nim")
    var symIdx = initTable[string, string]()
    symIdx["Vec2"] = "#vec2"
    resolveSignatureLinks(ingest.module, symIdx)
    var mentions = initTable[string, seq[SymbolMention]]()
    mentions["/library#sym-Vec2"] = @[SymbolMention(pageTitle: "Guide", routePath: "/")]
    let vm = newSymbolReferenceVM(ingest, "Vector Math",
      mentions = mentions,
      routePath = "/library")
    let r = MockRenderer()
    let tree = renderSymbolReference[MockRenderer, MockNode](r, vm)
    let mockHtml = serializeMock(tree)
    let ssrHtml = renderSymbolReferenceHtml(vm)
    check mockHtml == normalizeHtmlAttrs(ssrHtml)
    check ssrHtml.contains("<code class=\"docs-sym-inline-code docs-no-ligatures\">Vec2</code>")
    check ssrHtml.contains("×2")
    check ssrHtml.contains("Mentioned in:")
