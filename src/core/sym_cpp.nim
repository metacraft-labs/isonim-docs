## isonim-docs Layer 3 — C/C++ Clang JSON AST & portable `sym-cpp/1` frontend
## (`sym_cpp.nim`).
##
## Pure dual-target (`nim c` & `nim js`), tolerant on malformed input.

import std/[json, strutils]
import isonim/content/anchors
import ./symbol_ir

proc jStr(n: JsonNode; key: string; def = ""): string =
  if n == nil or n.kind != JObject or not n.hasKey(key): return def
  let v = n[key]
  if v.kind == JString: v.getStr() else: def

proc parseCppJson*(raw: string; fallbackName: string = ""): SymbolIngest =
  if raw.strip().len == 0:
    return SymbolIngest(ok: false, errors: @["empty C/C++ symbol JSON"])
  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return SymbolIngest(ok: false, errors: @["failed to parse C/C++ JSON: " & e.msg])
  except:
    return SymbolIngest(ok: false, errors: @["failed to parse C/C++ JSON: " & getCurrentExceptionMsg()])

  if doc.kind != JObject:
    return SymbolIngest(ok: false, errors: @["C/C++ symbol JSON root must be an object"])

  var module = SymbolModule(
    name: (if jStr(doc, "name").len > 0: jStr(doc, "name") else: fallbackName),
    lang: slCpp,
    version: jStr(doc, "version"),
    moduleDocMd: jStr(doc, "description"))
  var reg = newAnchorIdRegistry()

  # Portable `sym-cpp/1` format
  if jStr(doc, "schema") == "sym-cpp/1" and doc.hasKey("symbols") and doc["symbols"].kind == JArray:
    for s in doc["symbols"].items:
      if s.kind != JObject: continue
      let nm = jStr(s, "name")
      let owner = jStr(s, "ownerType")
      let disp = if owner.len > 0: owner & "." & nm else: nm
      let kLbl = jStr(s, "kind", "function")
      let sk = case kLbl.toLowerAscii()
        of "struct": skStruct
        of "class": skClass
        of "enum": skEnum
        of "type", "typedef", "using": skTypeAlias
        of "method": skMethod
        else: skFunction
      var badges: seq[SymbolBadgeKind] = @[]
      if s.hasKey("constexpr") and s["constexpr"].getBool(false): badges.add sbConst
      if s.hasKey("deprecated") and s["deprecated"].getBool(false): badges.add sbDeprecated
      let sig = jStr(s, "signature")
      let anchor = reg.nextRawId("sym-" & disp)
      module.symbols.add SymbolItem(
        anchorId: anchor, name: nm, displayName: disp,
        qualifiedName: (if module.name.len > 0: module.name & "::" & disp else: disp),
        kind: sk, kindLabel: kLbl, lang: slCpp, visibility: svPublic,
        badges: badges, signature: sig,
        signatureTokens: tokenizeSignature(sig, slCpp),
        docstringMd: jStr(s, "doc"), ownerType: owner)
    resolveSignatureLinks(module)
    return SymbolIngest(ok: true, module: module)

  # Clang `-Xclang -ast-dump=json` format (`kind == "TranslationUnitDecl"`)
  if jStr(doc, "kind") == "TranslationUnitDecl" and doc.hasKey("inner"):
    proc walkClang(nodes: JsonNode; owner: string) =
      if nodes == nil or nodes.kind != JArray: return
      for n in nodes.items:
        if n.kind != JObject: continue
        let k = jStr(n, "kind")
        let nm = jStr(n, "name")
        case k
        of "NamespaceDecl":
          walkClang(n.getOrDefault("inner"), owner)
        of "CXXRecordDecl", "RecordDecl":
          if nm.len > 0:
            let tagUsed = jStr(n, "tagUsed", "struct")
            let sig = tagUsed & " " & nm
            let anchor = reg.nextRawId("sym-" & nm)
            module.symbols.add SymbolItem(
              anchorId: anchor, name: nm, displayName: nm,
              qualifiedName: nm,
              kind: (if tagUsed == "class": skClass else: skStruct),
              kindLabel: tagUsed, lang: slCpp, visibility: svPublic,
              signature: sig, signatureTokens: tokenizeSignature(sig, slCpp))
            walkClang(n.getOrDefault("inner"), nm)
        of "FunctionDecl", "CXXMethodDecl":
          if nm.len > 0:
            let qType = if n.hasKey("type") and n["type"].kind == JObject: jStr(n["type"], "qualType") else: ""
            let sig = (if qType.len > 0: qType & " " else: "") & nm
            let disp = if owner.len > 0: owner & "." & nm else: nm
            let anchor = reg.nextRawId("sym-" & disp)
            var badges: seq[SymbolBadgeKind] = @[]
            if n.hasKey("constexpr") and n["constexpr"].getBool(false): badges.add sbConst
            module.symbols.add SymbolItem(
              anchorId: anchor, name: nm, displayName: disp,
              qualifiedName: disp,
              kind: (if owner.len > 0: skMethod else: skFunction),
              kindLabel: (if owner.len > 0: "method" else: "fn"),
              lang: slCpp, visibility: svPublic, badges: badges,
              signature: sig, signatureTokens: tokenizeSignature(sig, slCpp),
              ownerType: owner)
        else: discard

    walkClang(doc["inner"], "")
    resolveSignatureLinks(module)
    return SymbolIngest(ok: true, module: module)

  SymbolIngest(ok: false, errors: @["unrecognized C/C++ JSON format: expected TranslationUnitDecl or sym-cpp/1"])
