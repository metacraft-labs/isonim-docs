## isonim-docs Layer 3 — Rust `rustdoc --output-format json` frontend (`sym_rustdoc.nim`).
##
## Supports `format_version` 33..53 (emitting a clear version diagnostic outside
## that range). Pure dual-target (`nim c` & `nim js`), tolerant on malformed input.

import std/[json, strutils, tables]
import isonim/content/anchors
import ./symbol_ir

const
  rustdocMinFormatVersion* = 33
  rustdocMaxFormatVersion* = 53

proc jStr(n: JsonNode; key: string; def = ""): string =
  if n == nil or n.kind != JObject or not n.hasKey(key): return def
  let v = n[key]
  if v.kind == JString: v.getStr()
  elif v.kind == JInt: $v.getInt()
  else: def

proc renderRustType(t: JsonNode): string =
  if t == nil: return ""
  if t.kind == JString: return t.getStr()
  if t.kind != JObject: return ""
  if t.hasKey("primitive"): return jStr(t, "primitive")
  if t.hasKey("generic"): return jStr(t, "generic")
  if t.hasKey("resolved_path"):
    let rp = t["resolved_path"]
    result = jStr(rp, "name", jStr(rp, "path"))
    if rp.hasKey("args") and rp["args"].kind == JObject and rp["args"].hasKey("angle_bracketed"):
      let ab = rp["args"]["angle_bracketed"]
      if ab.hasKey("args") and ab["args"].kind == JArray and ab["args"].len > 0:
        var parts: seq[string] = @[]
        for a in ab["args"].items:
          if a.kind == JObject and a.hasKey("type"):
            parts.add renderRustType(a["type"])
          elif a.kind == JObject and a.hasKey("lifetime"):
            parts.add jStr(a, "lifetime")
        if parts.len > 0:
          result.add "<" & parts.join(", ") & ">"
    return result
  if t.hasKey("borrowed_ref"):
    let br = t["borrowed_ref"]
    let lt = jStr(br, "lifetime")
    let isMut = br.hasKey("is_mutable") and br["is_mutable"].kind == JBool and br["is_mutable"].getBool()
    result = "&"
    if lt.len > 0: result.add lt & " "
    if isMut: result.add "mut "
    result.add renderRustType(br.getOrDefault("type"))
    return result
  if t.hasKey("slice"):
    return "[" & renderRustType(t["slice"]) & "]"
  "_"

proc parseRustdocJson*(raw: string; fallbackName: string = ""): SymbolIngest =
  if raw.strip().len == 0:
    return SymbolIngest(ok: false, errors: @["empty rustdoc JSON"])
  var doc: JsonNode
  try:
    doc = parseJson(raw)
  except CatchableError as e:
    return SymbolIngest(ok: false, errors: @["failed to parse rustdoc JSON: " & e.msg])
  except:
    return SymbolIngest(ok: false, errors: @["failed to parse rustdoc JSON: " & getCurrentExceptionMsg()])

  if doc.kind != JObject or not doc.hasKey("format_version") or not doc.hasKey("index"):
    return SymbolIngest(ok: false, errors: @["not a valid rustdoc JSON document (missing format_version/index)"])

  let fv = if doc["format_version"].kind == JInt: doc["format_version"].getInt() else: -1
  if fv < rustdocMinFormatVersion or fv > rustdocMaxFormatVersion:
    return SymbolIngest(ok: false,
      errors: @["unsupported rustdoc format_version " & $fv & " (supported range: " &
        $rustdocMinFormatVersion & ".." & $rustdocMaxFormatVersion & ")"])

  let index = doc["index"]
  if index.kind != JObject:
    return SymbolIngest(ok: false, errors: @["rustdoc index is not a JSON object"])

  var module = SymbolModule(lang: slRust, name: fallbackName)
  let rootId = if doc.hasKey("root"):
    (if doc["root"].kind == JInt: $doc["root"].getInt() else: jStr(doc, "root"))
  else: ""
  if rootId.len > 0 and index.hasKey(rootId):
    let rootItem = index[rootId]
    if jStr(rootItem, "name").len > 0: module.name = jStr(rootItem, "name")
    module.moduleDocMd = jStr(rootItem, "docs")
  if doc.hasKey("crate_version") and doc["crate_version"].kind == JString:
    module.version = doc["crate_version"].getStr()

  # Map method ID -> (ownerType, traitName) from impl blocks
  var methodOwner = initTable[string, tuple[ownerType, traitName: string]]()
  var implGroups: seq[tuple[traitName, forType, generics: string, itemIds: seq[string]]] = @[]

  for _, item in index.fields:
    if item.kind != JObject or not item.hasKey("inner") or item["inner"].kind != JObject: continue
    let inner = item["inner"]
    if inner.hasKey("impl") and inner["impl"].kind == JObject:
      let imp = inner["impl"]
      let forType = renderRustType(imp.getOrDefault("for"))
      let traitNode = imp.getOrDefault("trait")
      let traitName = if traitNode != nil and traitNode.kind == JObject: jStr(traitNode, "name", jStr(traitNode, "path")) else: ""
      var ids: seq[string] = @[]
      if imp.hasKey("items") and imp["items"].kind == JArray:
        for idN in imp["items"].items:
          let idStr = if idN.kind == JInt: $idN.getInt() else: idN.getStr()
          methodOwner[idStr] = (forType, traitName)
          ids.add idStr
      if traitName.len > 0:
        implGroups.add (traitName, forType, "", ids)

  var reg = newAnchorIdRegistry()
  var idToAnchor = initTable[string, string]()

  for idKey, item in index.fields:
    if idKey == rootId or item.kind != JObject or not item.hasKey("inner"): continue
    let inner = item["inner"]
    if inner.kind != JObject: continue
    let nm = jStr(item, "name")
    if nm.len == 0: continue

    let visStr = jStr(item, "visibility", "public")
    let vis = case visStr
      of "public": svPublic
      of "crate", "restricted": svInternal
      else: svPrivate
    if vis == svPrivate: continue

    var kind = skFunction
    var kLbl = "fn"
    var sig = ""
    var params: seq[SymbolParamDoc] = @[]
    var retToks: seq[SignatureToken] = @[]
    var badges: seq[SymbolBadgeKind] = @[]

    if item.hasKey("deprecation") and item["deprecation"].kind != JNull:
      badges.add sbDeprecated

    if inner.hasKey("struct"):
      kind = skStruct; kLbl = "struct"
      sig = "pub struct " & nm
    elif inner.hasKey("enum"):
      kind = skEnum; kLbl = "enum"
      sig = "pub enum " & nm
    elif inner.hasKey("trait"):
      kind = skTrait; kLbl = "trait"
      sig = "pub trait " & nm
    elif inner.hasKey("type_alias"):
      kind = skTypeAlias; kLbl = "type"
      let ta = inner["type_alias"]
      sig = "pub type " & nm & " = " & renderRustType(ta.getOrDefault("type"))
    elif inner.hasKey("constant"):
      kind = skConstant; kLbl = "const"
      badges.add sbConst
      let c = inner["constant"]
      sig = "pub const " & nm & ": " & renderRustType(c.getOrDefault("type"))
    elif inner.hasKey("function"):
      let fnObj = inner["function"]
      let hdr = fnObj.getOrDefault("header")
      var prefixes: seq[string] = @["pub"]
      if hdr != nil and hdr.kind == JObject:
        if hdr.hasKey("is_const") and hdr["is_const"].getBool(false):
          badges.add sbConst; prefixes.add "const"
        if hdr.hasKey("is_async") and hdr["is_async"].getBool(false):
          badges.add sbAsync; prefixes.add "async"
        if hdr.hasKey("is_unsafe") and hdr["is_unsafe"].getBool(false):
          badges.add sbUnsafe; prefixes.add "unsafe"
      let decl = fnObj.getOrDefault("sig")
      let declNode = if decl != nil and decl.kind == JObject: decl else: fnObj.getOrDefault("decl")
      var pParts: seq[string] = @[]
      var retStr = ""
      if declNode != nil and declNode.kind == JObject:
        if declNode.hasKey("inputs") and declNode["inputs"].kind == JArray:
          for inp in declNode["inputs"].items:
            if inp.kind == JArray and inp.len >= 2:
              let pn = inp[0].getStr()
              let pt = renderRustType(inp[1])
              pParts.add pn & ": " & pt
              params.add SymbolParamDoc(name: pn, typeTokens: tokenizeSignature(pt, slRust))
        if declNode.hasKey("output") and declNode["output"].kind != JNull:
          retStr = renderRustType(declNode["output"])
          retToks = tokenizeSignature(retStr, slRust)
      sig = prefixes.join(" ") & " fn " & nm & "(" & pParts.join(", ") & ")" &
        (if retStr.len > 0: " -> " & retStr else: "")
    else:
      continue

    let (ownerType, traitName) = methodOwner.getOrDefault(idKey, ("", ""))
    if ownerType.len > 0 and kind == skFunction:
      kind = skMethod
    let disp = if ownerType.len > 0: ownerType & "." & nm else: nm
    let anchor = reg.nextRawId("sym-" & disp)
    idToAnchor[idKey] = anchor

    var src = SymbolSourceSnippet()
    if item.hasKey("span") and item["span"].kind == JObject:
      let sp = item["span"]
      src.filePath = jStr(sp, "filename")
      if sp.hasKey("begin") and sp["begin"].kind == JArray and sp["begin"].len > 0:
        src.startLine = sp["begin"][0].getInt(0)
      if sp.hasKey("end") and sp["end"].kind == JArray and sp["end"].len > 0:
        src.endLine = sp["end"][0].getInt(0)

    module.symbols.add SymbolItem(
      anchorId: anchor,
      name: nm,
      displayName: disp,
      qualifiedName: (if module.name.len > 0: module.name & "::" & disp else: disp),
      kind: kind,
      kindLabel: kLbl,
      lang: slRust,
      visibility: vis,
      badges: badges,
      signature: sig,
      signatureTokens: tokenizeSignature(sig, slRust),
      params: params,
      returnTokens: retToks,
      docstringMd: jStr(item, "docs"),
      ownerType: ownerType,
      traitName: traitName,
      source: src)

  for g in implGroups:
    var mAnchors: seq[string] = @[]
    for mid in g.itemIds:
      if idToAnchor.hasKey(mid): mAnchors.add idToAnchor[mid]
    module.traitImpls.add TraitImplGroup(
      traitName: g.traitName,
      forType: g.forType,
      generics: g.generics,
      methods: mAnchors)

  resolveSignatureLinks(module)
  SymbolIngest(ok: true, module: module)
