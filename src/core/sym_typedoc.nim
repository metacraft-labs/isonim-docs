## isonim-docs Layer 3 — TypeScript `typedoc --json` frontend (`sym_typedoc.nim`).
##
## Pure dual-target (`nim c` & `nim js`), tolerant on malformed input.

import std/[json, strutils]
import isonim/content/anchors
import ./symbol_ir

proc jStr(n: JsonNode; key: string; def = ""): string =
  if n == nil or n.kind != JObject or not n.hasKey(key): return def
  let v = n[key]
  if v.kind == JString: v.getStr() else: def

proc renderTsType(t: JsonNode): string =
  if t == nil or t.kind != JObject: return "unknown"
  let kind = jStr(t, "type")
  case kind
  of "intrinsic", "reference":
    result = jStr(t, "name", "unknown")
    if t.hasKey("typeArguments") and t["typeArguments"].kind == JArray and t["typeArguments"].len > 0:
      var args: seq[string] = @[]
      for a in t["typeArguments"].items: args.add renderTsType(a)
      result.add "<" & args.join(", ") & ">"
  of "array":
    result = renderTsType(t.getOrDefault("elementType")) & "[]"
  of "union":
    var parts: seq[string] = @[]
    if t.hasKey("types") and t["types"].kind == JArray:
      for u in t["types"].items: parts.add renderTsType(u)
    result = parts.join(" | ")
  of "intersection":
    var parts: seq[string] = @[]
    if t.hasKey("types") and t["types"].kind == JArray:
      for u in t["types"].items: parts.add renderTsType(u)
    result = parts.join(" & ")
  of "literal":
    let v = t.getOrDefault("value")
    result =
      if v == nil: "null"
      elif v.kind == JString: "\"" & v.getStr() & "\""
      else: $v
  else:
    result = jStr(t, "name", "unknown")

proc extractTsDoc(node: JsonNode): tuple[doc: string, badges: seq[SymbolBadgeKind]] =
  let comment = node.getOrDefault("comment")
  if comment == nil or comment.kind != JObject: return
  if comment.hasKey("summary") and comment["summary"].kind == JArray:
    var parts: seq[string] = @[]
    for s in comment["summary"].items:
      parts.add jStr(s, "text")
    result.doc = parts.join("")
  if comment.hasKey("blockTags") and comment["blockTags"].kind == JArray:
    for bt in comment["blockTags"].items:
      let tag = jStr(bt, "tag").toLowerAscii()
      if tag == "@deprecated" and sbDeprecated notin result.badges: result.badges.add sbDeprecated
      if tag == "@experimental" and sbExperimental notin result.badges: result.badges.add sbExperimental
  if comment.hasKey("modifierTags") and comment["modifierTags"].kind == JArray:
    for mt in comment["modifierTags"].items:
      let tag = mt.getStr("").toLowerAscii()
      if tag == "@deprecated" and sbDeprecated notin result.badges: result.badges.add sbDeprecated
      if tag == "@experimental" and sbExperimental notin result.badges: result.badges.add sbExperimental
      if tag == "@readonly" and sbReadOnly notin result.badges: result.badges.add sbReadOnly

proc parseTypeDocJson*(raw: string; fallbackName: string = ""): SymbolIngest =
  if raw.strip().len == 0:
    return SymbolIngest(ok: false, errors: @["empty TypeDoc JSON"])
  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return SymbolIngest(ok: false, errors: @["failed to parse TypeDoc JSON: " & e.msg])
  except:
    return SymbolIngest(ok: false, errors: @["failed to parse TypeDoc JSON: " & getCurrentExceptionMsg()])

  if doc.kind != JObject or not doc.hasKey("children"):
    return SymbolIngest(ok: false, errors: @["not a valid TypeDoc JSON document (missing children)"])

  var module = SymbolModule(
    name: (if jStr(doc, "name").len > 0: jStr(doc, "name") else: fallbackName),
    lang: slTypeScript,
    version: jStr(doc, "packageVersion"))
  var reg = newAnchorIdRegistry()

  proc visit(children: JsonNode; ownerType: string) =
    if children == nil or children.kind != JArray: return
    for ch in children.items:
      if ch.kind != JObject: continue
      let nm = jStr(ch, "name")
      let kindStr = jStr(ch, "kindString").toLowerAscii()
      let kindInt = if ch.hasKey("kind") and ch["kind"].kind == JInt: ch["kind"].getInt() else: 0
      var (docMd, badges) = extractTsDoc(ch)
      var vis = svPublic
      let flags = ch.getOrDefault("flags")
      if flags != nil and flags.kind == JObject:
        if flags.hasKey("isPrivate") and flags["isPrivate"].getBool(false): vis = svPrivate
        elif flags.hasKey("isProtected") and flags["isProtected"].getBool(false): vis = svProtected
        elif flags.hasKey("isInternal") and flags["isInternal"].getBool(false): vis = svInternal
        if flags.hasKey("isReadonly") and flags["isReadonly"].getBool(false) and sbReadOnly notin badges:
          badges.add sbReadOnly
      if vis == svPrivate: continue

      let isInterface = kindStr == "interface" or kindInt == 256
      let isClass = kindStr == "class" or kindInt == 128
      let isTypeAlias = kindStr == "type alias" or kindInt == 2097152 or kindInt == 4194304
      let isFunc = kindStr in ["function", "method", "call signature"] or kindInt in [64, 2048]

      if isInterface or isClass or isTypeAlias:
        let sk = if isInterface: skTrait elif isClass: skClass else: skTypeAlias
        let kLbl = if isInterface: "interface" elif isClass: "class" else: "type"
        var sig = "export " & kLbl & " " & nm
        if isTypeAlias and ch.hasKey("type"):
          sig.add " = " & renderTsType(ch["type"])
        let anchor = reg.nextRawId("sym-" & nm)
        module.symbols.add SymbolItem(
          anchorId: anchor, name: nm, displayName: nm,
          qualifiedName: module.name & "." & nm,
          kind: sk, kindLabel: kLbl, lang: slTypeScript,
          visibility: vis, badges: badges, signature: sig,
          signatureTokens: tokenizeSignature(sig, slTypeScript),
          docstringMd: docMd)
        if ch.hasKey("children"):
          visit(ch["children"], nm)
      elif isFunc:
        let sigs = ch.getOrDefault("signatures")
        if sigs != nil and sigs.kind == JArray and sigs.len > 0:
          for sNode in sigs.items:
            var (sDoc, sBadges) = extractTsDoc(sNode)
            for b in badges:
              if b notin sBadges: sBadges.add b
            if sDoc.len == 0: sDoc = docMd
            var pDocs: seq[SymbolParamDoc] = @[]
            var pStrs: seq[string] = @[]
            if sNode.hasKey("parameters") and sNode["parameters"].kind == JArray:
              for p in sNode["parameters"].items:
                let pn = jStr(p, "name")
                let pt = renderTsType(p.getOrDefault("type"))
                pStrs.add pn & ": " & pt
                pDocs.add SymbolParamDoc(name: pn, typeTokens: tokenizeSignature(pt, slTypeScript))
            let retStr = renderTsType(sNode.getOrDefault("type"))
            let prefix = if ownerType.len > 0: "" else: "export function "
            let sig = prefix & nm & "(" & pStrs.join(", ") & "): " & retStr
            let disp = if ownerType.len > 0: ownerType & "." & nm else: nm
            let anchor = reg.nextRawId("sym-" & disp)
            module.symbols.add SymbolItem(
              anchorId: anchor, name: nm, displayName: disp,
              qualifiedName: module.name & "." & disp,
              overloadSummary: "(" & pStrs.join(", ") & ") -> " & retStr,
              kind: (if ownerType.len > 0: skMethod else: skFunction),
              kindLabel: (if ownerType.len > 0: "method" else: "function"),
              lang: slTypeScript, visibility: vis, badges: sBadges,
              signature: sig, signatureTokens: tokenizeSignature(sig, slTypeScript),
              params: pDocs, returnTokens: tokenizeSignature(retStr, slTypeScript),
              docstringMd: sDoc, ownerType: ownerType)
      elif ch.hasKey("children"):
        visit(ch["children"], ownerType)

  visit(doc["children"], "")
  resolveSignatureLinks(module)
  SymbolIngest(ok: true, module: module)
