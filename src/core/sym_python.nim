## isonim-docs Layer 3 — Python `griffe dump` JSON frontend (`sym_python.nim`).
##
## Pure dual-target (`nim c` & `nim js`), tolerant on malformed input.

import std/[json, strutils, tables]
import isonim/content/anchors
import ./symbol_ir

proc jStr(n: JsonNode; key: string; def = ""): string =
  if n == nil or n.kind != JObject or not n.hasKey(key): return def
  let v = n[key]
  if v.kind == JString: v.getStr() else: def

proc pyDocstring(n: JsonNode): string =
  let d = n.getOrDefault("docstring")
  if d == nil: return ""
  if d.kind == JString: d.getStr()
  elif d.kind == JObject: jStr(d, "value")
  else: ""

proc parseGriffeJson*(raw: string; fallbackName: string = ""): SymbolIngest =
  if raw.strip().len == 0:
    return SymbolIngest(ok: false, errors: @["empty griffe JSON"])
  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return SymbolIngest(ok: false, errors: @["failed to parse griffe JSON: " & e.msg])
  except:
    return SymbolIngest(ok: false, errors: @["failed to parse griffe JSON: " & getCurrentExceptionMsg()])

  if doc.kind != JObject or not doc.hasKey("members"):
    return SymbolIngest(ok: false, errors: @["not a valid griffe JSON document (missing members)"])

  var module = SymbolModule(
    name: (if jStr(doc, "name").len > 0: jStr(doc, "name") else: fallbackName),
    lang: slPython,
    moduleDocMd: pyDocstring(doc))
  var reg = newAnchorIdRegistry()

  proc visitMembers(members: JsonNode; ownerType: string) =
    if members == nil or members.kind != JObject: return
    for mKey, mNode in members.fields:
      if mNode.kind != JObject: continue
      let nm = if jStr(mNode, "name").len > 0: jStr(mNode, "name") else: mKey
      let vis = if nm.startsWith("__") and not nm.endsWith("__"): svPrivate
                elif nm.startsWith("_") and not nm.startsWith("__"): svInternal
                else: svPublic
      if vis == svPrivate: continue
      let kind = jStr(mNode, "kind").toLowerAscii()
      var badges: seq[SymbolBadgeKind] = @[]
      var attrs: seq[string] = @[]
      if mNode.hasKey("labels") and mNode["labels"].kind == JArray:
        for l in mNode["labels"].items:
          let ls = l.getStr("")
          if ls == "async": badges.add sbAsync
          if ls == "property": badges.add sbReadOnly
          if ls.len > 0: attrs.add "@" & ls

      if kind == "class":
        let sig = "class " & nm
        let anchor = reg.nextRawId("sym-" & nm)
        module.symbols.add SymbolItem(
          anchorId: anchor, name: nm, displayName: nm,
          qualifiedName: module.name & "." & nm,
          kind: skClass, kindLabel: "class", lang: slPython,
          visibility: vis, badges: badges, pragmasOrAttrs: attrs,
          signature: sig, signatureTokens: tokenizeSignature(sig, slPython),
          docstringMd: pyDocstring(mNode))
        if mNode.hasKey("members"):
          visitMembers(mNode["members"], nm)
      elif kind == "function":
        var pDocs: seq[SymbolParamDoc] = @[]
        var pStrs: seq[string] = @[]
        if mNode.hasKey("parameters") and mNode["parameters"].kind == JArray:
          for p in mNode["parameters"].items:
            let pn = jStr(p, "name")
            let pt = jStr(p, "annotation")
            let pd = jStr(p, "default")
            var piece = pn
            if pt.len > 0: piece.add ": " & pt
            if pd.len > 0: piece.add " = " & pd
            pStrs.add piece
            pDocs.add SymbolParamDoc(name: pn,
              typeTokens: (if pt.len > 0: tokenizeSignature(pt, slPython) else: @[]),
              defaultVal: pd,
              description: jStr(p, "description"))
        let ret = jStr(mNode, "returns")
        let retDoc = jStr(mNode, "return_doc")
        var raisesList: seq[string] = @[]
        if mNode.hasKey("raises") and mNode["raises"].kind == JArray:
          for errNode in mNode["raises"].items:
            let es = errNode.getStr("")
            if es.len > 0:
              raisesList.add es
        let prefix = if sbAsync in badges: "async def " else: "def "
        let sig = prefix & nm & "(" & pStrs.join(", ") & ")" &
          (if ret.len > 0: " -> " & ret else: "")
        let disp = if ownerType.len > 0: ownerType & "." & nm else: nm
        let anchor = reg.nextRawId("sym-" & disp)
        module.symbols.add SymbolItem(
          anchorId: anchor, name: nm, displayName: disp,
          qualifiedName: module.name & "." & disp,
          kind: (if ownerType.len > 0: skMethod else: skFunction),
          kindLabel: "def", lang: slPython, visibility: vis, badges: badges,
          pragmasOrAttrs: attrs, signature: sig,
          signatureTokens: tokenizeSignature(sig, slPython),
          params: pDocs,
          returnTokens: (if ret.len > 0: tokenizeSignature(ret, slPython) else: @[]),
          returnDoc: retDoc,
          raisesOrErrors: raisesList,
          docstringMd: pyDocstring(mNode), ownerType: ownerType)

  visitMembers(doc["members"], "")
  resolveSignatureLinks(module)
  SymbolIngest(ok: true, module: module)
