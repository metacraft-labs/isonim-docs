## isonim-docs Layer 3 — Multi-language Symbol Artifact Dispatcher (`symbol_ingest.nim`).
##
## Deterministically selects the appropriate language frontend (Nim `.nim` or
## `nim jsondoc`, Rust `rustdoc` JSON, TypeScript `TypeDoc` JSON, Python
## `griffe` JSON, C/C++ Clang JSON / `sym-cpp/1`) from file extension and JSON
## root-key sniffing. Pure dual-target (`nim c` & `nim js`).

import std/[json, strutils]
import isonim/content/anchors
import ./nimdoc
import ./symbol_ir
export symbol_ir
import ./sym_rustdoc
import ./sym_typedoc
import ./sym_python
import ./sym_cpp

proc parseNimJsonDoc(doc: JsonNode; fallbackName: string): SymbolIngest =
  var module = SymbolModule(name: fallbackName, lang: slNim)
  var reg = newAnchorIdRegistry()
  if doc.hasKey("moduleDescription") and doc["moduleDescription"].kind == JString:
    module.moduleDocMd = doc["moduleDescription"].getStr()
  if doc.hasKey("entries") and doc["entries"].kind == JArray:
    for e in doc["entries"].items:
      if e.kind != JObject: continue
      let nm = if e.hasKey("name"): e["name"].getStr("") else: ""
      if nm.len == 0: continue
      let typ = if e.hasKey("type"): e["type"].getStr("") else: "skProc"
      let sig = if e.hasKey("code"): e["code"].getStr("") else: nm
      let docMd = if e.hasKey("description"): e["description"].getStr("") else: ""
      let sk = case typ
        of "skType": skType
        of "skMacro": skMacro
        of "skTemplate": skTemplate
        of "skIterator": skIterator
        of "skConst": skConstant
        else: skFunction
      let kLbl = case sk
        of skType: "type"
        of skMacro: "macro"
        of skTemplate: "template"
        of skIterator: "iterator"
        of skConstant: "const"
        else: "proc"
      let anchor = reg.nextRawId("sym-" & nm)
      module.symbols.add SymbolItem(
        anchorId: anchor, name: nm, displayName: nm,
        qualifiedName: (if fallbackName.len > 0: fallbackName & "." & nm else: nm),
        kind: sk, kindLabel: kLbl, lang: slNim, visibility: svPublic,
        signature: sig, signatureTokens: tokenizeSignature(sig, slNim),
        docstringMd: docMd)
  resolveSignatureLinks(module)
  SymbolIngest(ok: true, module: module)

proc ingestSymbolArtifact*(raw: string; contentPath: string = "";
                           langOverride: string = "";
                           repoBaseUrl: string = ""): SymbolIngest =
  let fallbackName = moduleNameFromPath(contentPath).replace(".json", "")
  let trimmed = raw.strip()
  if trimmed.len == 0:
    return SymbolIngest(ok: true, module: SymbolModule(name: fallbackName, lang: slNim))

  let lowerPath = contentPath.toLowerAscii()
  let looksJson = lowerPath.endsWith(".json") or (trimmed.len > 0 and trimmed[0] == '{')

  if langOverride.toLowerAscii() == "nim" or (not looksJson and langOverride.len == 0):
    let nimIngest = parseNimDoc(raw, fallbackName)
    let symMod = nimModuleToSymbolModule(nimIngest.module, raw, contentPath, repoBaseUrl)
    return SymbolIngest(ok: nimIngest.ok, module: symMod, errors: nimIngest.errors)

  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return SymbolIngest(ok: false, errors: @["failed to parse symbol JSON: " & e.msg])
  except:
    return SymbolIngest(ok: false, errors: @["failed to parse symbol JSON: " & getCurrentExceptionMsg()])

  if doc.kind != JObject:
    return SymbolIngest(ok: false, errors: @["symbol JSON root must be an object"])

  let ov = langOverride.toLowerAscii()
  if ov == "rust" or (doc.hasKey("format_version") and doc.hasKey("index")):
    return parseRustdocJson(raw, fallbackName)
  if ov in ["ts", "typescript"] or (doc.hasKey("schemaVersion") and doc.hasKey("children")):
    return parseTypeDocJson(raw, fallbackName)
  if ov in ["py", "python"] or (doc.hasKey("kind") and doc["kind"].getStr("") == "module" and doc.hasKey("members")):
    return parseGriffeJson(raw, fallbackName)
  if ov in ["c", "cpp", "c++"] or
     (doc.hasKey("kind") and doc["kind"].getStr("") == "TranslationUnitDecl") or
     (doc.hasKey("schema") and doc["schema"].getStr("") == "sym-cpp/1"):
    return parseCppJson(raw, fallbackName)
  if doc.hasKey("orig") and doc.hasKey("entries"):
    return parseNimJsonDoc(doc, fallbackName)

  SymbolIngest(ok: false, errors: @["unrecognized symbol JSON format"])
