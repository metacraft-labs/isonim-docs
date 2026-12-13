## isonim-docs Layer 2 — CLI Reference Component (`cli_reference.nim`).
##
## Renders `CliReferenceVM` in a strict three-column desktop layout inside
## `.docs-ref-layout` (Left Command Tree, Center Synopsis + Positionals +
## Filterable Grouped Flags + Env Precedence Matrix + Exit Codes Matrix +
## Retired Spellings, Right Sticky Real-World Recipes + Shell Completions).
##
## `renderCliReference*[R, E]` (MockRenderer / browser DOM) and
## `renderCliReferenceHtml*` (SSR string mode) emit byte-for-byte identical HTML.

import std/[strutils, tables]
import isonim/ssr/escape
import ./schema_tree
import ../core/clispec_ingest
import ../core/cli_reference_vm

const
  cliLayoutClass* = "docs-ref-layout docs-cli-layout"
  cliNavClass* = "docs-ref-nav docs-cli-nav"
  cliContentClass* = "docs-ref-main docs-cli-content"
  cliRailClass* = "docs-ref-rail docs-cli-examples"
  cliErrorClass* = "docs-cli-errors"
  cliSearchClass* = "docs-ref-search docs-cli-search"
  cliSynopsisClass* = "docs-cli-synopsis"
  cliTableClass* = "docs-ref-table docs-cli-table"
  cliEnvTableClass* = "docs-ref-table docs-cli-env-table"
  cliExitTableClass* = "docs-ref-table docs-cli-exit-table"

proc stabilityBadge(st: CliStability): tuple[cls, label: string] =
  case st
  of csStable: ("", "")
  of csExperimental: ("docs-badge-experimental", "EXPERIMENTAL")
  of csDeprecated: ("docs-badge-deprecated", "DEPRECATED")

proc exitBadgeClass(code: int; severity: string): string =
  if code == 0 or severity == "success": "docs-badge-exit-0"
  elif code == 2 or severity == "warning": "docs-badge-exit-2"
  else: "docs-badge-exit-1"

proc scopeLabel(s: CliFlagScope): string =
  case s
  of cfsAll: "All"
  of cfsRequired: "Required"
  of cfsLocal: "Local"
  of cfsInherited: "Inherited"
  of cfsEnvBacked: "Env-backed"

proc scopeKey(s: CliFlagScope): string =
  case s
  of cfsAll: "all"
  of cfsRequired: "required"
  of cfsLocal: "local"
  of cfsInherited: "inherited"
  of cfsEnvBacked: "env"

proc paramTypeText(p: CliParamSpec): string =
  if p.counted: return "count"
  if p.valueMode == cvmNone: return "flag"
  let base = if p.placeholder.len > 0: p.placeholder
             elif p.valueName.len > 0: "<" & p.valueName & ">"
             else: "<value>"
  if p.isList: base & "..." else: base

# --- MockRenderer / browser tree mode ------------------------------------

proc makeBadge[R, E](r: R; cls, label: string): E =
  let span = r.createElement("span")
  r.setAttribute(span, "class", "docs-badge " & cls)
  r.appendChild(span, r.createTextNode(label))
  span

proc addTd[R, E](r: R; tr: E; tag, txt: string; cls = "") =
  let td = r.createElement(tag)
  if cls.len > 0: r.setAttribute(td, "class", cls)
  r.appendChild(td, r.createTextNode(txt))
  r.appendChild(tr, td)

proc renderCliNav[R, E](r: R; vm: CliReferenceVM; tree: seq[CliTreeNode];
                        sidebarExtras: proc(nav: E) = nil): E =
  let nav = r.createElement("nav")
  r.setAttribute(nav, "class", cliNavClass)
  r.setAttribute(nav, "aria-label", "CLI commands")

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-ref-nav-header")
  let progSpan = r.createElement("span")
  r.setAttribute(progSpan, "class", "docs-ref-nav-title")
  r.appendChild(progSpan, r.createTextNode(vm.spec.program))
  r.appendChild(hdr, progSpan)
  if vm.spec.version.len > 0:
    let ver = r.createElement("span")
    r.setAttribute(ver, "class", "docs-badge docs-badge-optional docs-tabular")
    r.appendChild(ver, r.createTextNode("v" & vm.spec.version))
    r.appendChild(hdr, ver)
  r.appendChild(nav, hdr)

  let ul = r.createElement("ul")
  r.setAttribute(ul, "class", "docs-cli-tree")
  r.setAttribute(ul, "role", "tree")
  for node in tree:
    let li = r.createElement("li")
    r.setAttribute(li, "class", "docs-cli-tree-item")
    r.setAttribute(li, "role", "treeitem")
    r.setAttribute(li, "data-depth", $node.depth)
    if node.isActive:
      r.setAttribute(li, "aria-current", "location")
    let a = r.createElement("a")
    r.setAttribute(a, "class", "docs-cli-tree-link")
    r.setAttribute(a, "href", "#" & node.anchorId)
    r.setAttribute(a, "data-cli-target", node.anchorId)
    if node.isActive:
      r.setAttribute(a, "data-active", "true")
    let nameEl = r.createElement("span")
    r.setAttribute(nameEl, "class", "docs-cli-tree-name")
    r.appendChild(nameEl, r.createTextNode(node.name))
    r.appendChild(a, nameEl)
    let (sbCls, sbLbl) = stabilityBadge(node.stability)
    if sbLbl.len > 0:
      r.appendChild(a, makeBadge[R, E](r, sbCls, sbLbl))
    r.appendChild(li, a)
    r.appendChild(ul, li)
  r.appendChild(nav, ul)
  if sidebarExtras != nil:
    sidebarExtras(nav)
  nav

proc renderSynopsisBar[R, E](r: R; vm: CliReferenceVM; cmdAnchor: string): E =
  let syn = liveSynopsisFor(vm, cmdAnchor)
  let shell = vm.selectedShell.val
  let box = r.createElement("div")
  r.setAttribute(box, "class", cliSynopsisClass)
  r.setAttribute(box, "data-cli-synopsis", cmdAnchor)

  let bar = r.createElement("div")
  r.setAttribute(bar, "class", "docs-cli-synopsis-bar")

  let tabs = r.createElement("div")
  r.setAttribute(tabs, "class", "docs-ref-segmented")
  r.setAttribute(tabs, "role", "tablist")
  r.setAttribute(tabs, "aria-label", "Shell dialect")
  for (dialect, lbl) in [(csdSh, "sh"), (csdPwsh, "pwsh")]:
    let btn = r.createElement("button")
    r.setAttribute(btn, "type", "button")
    r.setAttribute(btn, "class", "docs-ref-seg-btn")
    r.setAttribute(btn, "role", "tab")
    r.setAttribute(btn, "aria-selected", (if shell == dialect: "true" else: "false"))
    r.setAttribute(btn, "tabindex", (if shell == dialect: "0" else: "-1"))
    r.setAttribute(btn, "data-cli-shell", lbl)
    r.appendChild(btn, r.createTextNode(lbl))
    r.appendChild(tabs, btn)
  r.appendChild(bar, tabs)

  let actions = r.createElement("div")
  r.setAttribute(actions, "class", "docs-cli-synopsis-actions")
  let resetBtn = r.createElement("button")
  r.setAttribute(resetBtn, "type", "button")
  r.setAttribute(resetBtn, "class", "docs-ref-btn-ghost")
  r.setAttribute(resetBtn, "data-cli-reset", cmdAnchor)
  r.appendChild(resetBtn, r.createTextNode("Reset"))
  r.appendChild(actions, resetBtn)

  let copyId = "syn:" & cmdAnchor
  let copied = vm.copiedId.val == copyId
  let copyBtn = r.createElement("button")
  r.setAttribute(copyBtn, "type", "button")
  r.setAttribute(copyBtn, "class", "docs-ref-btn-copy")
  r.setAttribute(copyBtn, "data-cli-copy", copyId)
  r.setAttribute(copyBtn, "data-copied", (if copied: "true" else: "false"))
  r.appendChild(copyBtn, r.createTextNode(if copied: "Copied!" else: "Copy"))
  r.appendChild(actions, copyBtn)
  r.appendChild(bar, actions)
  r.appendChild(box, bar)

  let pre = r.createElement("pre")
  r.setAttribute(pre, "class", "docs-cli-synopsis-code")
  let code = r.createElement("code")
  r.setAttribute(code, "class", "docs-no-ligatures")
  r.appendChild(code, r.createTextNode(syn.commandText))
  r.appendChild(pre, code)
  r.appendChild(box, pre)

  if syn.effectiveSideEffects.len > 0:
    let fx = r.createElement("div")
    r.setAttribute(fx, "class", "docs-cli-effects")
    r.setAttribute(fx, "role", "status")
    r.setAttribute(fx, "aria-live", "polite")
    for note in syn.effectiveSideEffects:
      let chip = r.createElement("span")
      r.setAttribute(chip, "class", "docs-badge docs-badge-dir-c2s")
      r.appendChild(chip, r.createTextNode(note.message))
      r.appendChild(fx, chip)
    r.appendChild(box, fx)

  if syn.conflicts.len > 0:
    let alert = r.createElement("div")
    r.setAttribute(alert, "class", "docs-cli-conflict-banner")
    r.setAttribute(alert, "role", "status")
    r.setAttribute(alert, "aria-live", "polite")
    for c in syn.conflicts:
      let p = r.createElement("p")
      r.setAttribute(p, "class", "docs-cli-conflict-msg")
      r.appendChild(p, r.createTextNode(c.message))
      r.appendChild(alert, p)
    r.appendChild(box, alert)

  box

proc renderFlagTable[R, E](r: R; vm: CliReferenceVM; cmdAnchor: string; grp: CliFlagGroup): E =
  let wrap = r.createElement("div")
  r.setAttribute(wrap, "class", "docs-cli-flag-group")
  let h3 = r.createElement("h3")
  r.setAttribute(h3, "class", "docs-ref-subheading")
  r.appendChild(h3, r.createTextNode(grp.title))
  r.appendChild(wrap, h3)

  let scroller = r.createElement("div")
  r.setAttribute(scroller, "class", "docs-ref-table-wrap")
  let table = r.createElement("table")
  r.setAttribute(table, "class", cliTableClass)
  let thead = r.createElement("thead")
  let htr = r.createElement("tr")
  for h in ["Use", "Option", "Type & Default", "Description"]:
    addTd[R, E](r, htr, "th", h)
  r.appendChild(thead, htr)
  r.appendChild(table, thead)

  let tbody = r.createElement("tbody")
  let vals = vm.builderValues.val
  for item in grp.params:
    let p = item.spec
    let tr = r.createElement("tr")
    r.setAttribute(tr, "id", item.anchorId)
    r.setAttribute(tr, "data-cli-param", p.name)
    let bv = vals.getOrDefault(builderKey(cmdAnchor, p.name), CliBuilderValue())

    # Builder control cell
    let ctrlTd = r.createElement("td")
    r.setAttribute(ctrlTd, "class", "docs-cli-builder-cell")
    let chk = r.createElement("input")
    r.setAttribute(chk, "type", "checkbox")
    r.setAttribute(chk, "class", "docs-cli-builder-check")
    r.setAttribute(chk, "aria-label", "Include " & p.name)
    r.setAttribute(chk, "data-cli-cmd", cmdAnchor)
    r.setAttribute(chk, "data-cli-param", p.name)
    if bv.enabled: r.setAttribute(chk, "checked", "checked")
    r.appendChild(ctrlTd, chk)
    r.appendChild(tr, ctrlTd)

    # Option spelling cell
    let spTd = r.createElement("td")
    r.setAttribute(spTd, "class", "docs-cli-flag-cell")
    let spCode = r.createElement("code")
    r.setAttribute(spCode, "class", "docs-cli-flag-spelling docs-no-ligatures")
    r.appendChild(spCode, r.createTextNode(p.spellings.join(", ")))
    r.appendChild(spTd, spCode)
    let badgesDiv = r.createElement("div")
    r.setAttribute(badgesDiv, "class", "docs-cli-flag-badges")
    if p.required: r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-required", "REQUIRED"))
    if p.inherited: r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-optional", "INHERITED"))
    if p.exclusiveGroup.len > 0:
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-deprecated", "MUTUALLY EXCLUSIVE"))
    if p.stability == csDeprecated:
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-deprecated", "DEPRECATED"))
    elif p.stability == csExperimental:
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-experimental", "EXPERIMENTAL"))
    for ev in p.envVars:
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-dir-c2s", "ENV: " & ev))
    for eff in p.alsoSets:
      let lbl = if eff.value.len > 0: "ALSO SETS: " & eff.param & "=" & eff.value else: "ALSO SETS: " & eff.param
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-notification", lbl))
    for imp in p.implies:
      let lbl = if imp.value.len > 0: "IMPLIES: " & imp.param & "=" & imp.value else: "IMPLIES: " & imp.param
      r.appendChild(badgesDiv, makeBadge[R, E](r, "docs-badge-dir-s2c", lbl))
    r.appendChild(spTd, badgesDiv)
    r.appendChild(tr, spTd)

    # Type & Default cell
    let typTd = r.createElement("td")
    r.setAttribute(typTd, "class", "docs-cli-type-cell")
    let tSpan = r.createElement("code")
    r.setAttribute(tSpan, "class", "docs-cli-type-chip")
    r.appendChild(tSpan, r.createTextNode(paramTypeText(p)))
    r.appendChild(typTd, tSpan)
    if p.choices.len > 0:
      let ch = r.createElement("div")
      r.setAttribute(ch, "class", "docs-cli-meta-line")
      r.appendChild(ch, r.createTextNode("choices: " & p.choices.join(" | ")))
      r.appendChild(typTd, ch)
    if p.hasDefault:
      let df = r.createElement("div")
      r.setAttribute(df, "class", "docs-cli-meta-line")
      let defDisp = if p.defaultVal.len == 0: "\"\"" else: p.defaultVal
      r.appendChild(df, r.createTextNode("default: " & defDisp))
      r.appendChild(typTd, df)
    r.appendChild(tr, typTd)

    # Description cell
    let descTd = r.createElement("td")
    r.appendChild(descTd, r.createTextNode(p.help))
    if p.negation.len > 0:
      let neg = r.createElement("div")
      r.setAttribute(neg, "class", "docs-cli-meta-line")
      r.appendChild(neg, r.createTextNode("Negation: " & p.negation))
      r.appendChild(descTd, neg)
    r.appendChild(tr, descTd)

    r.appendChild(tbody, tr)
  r.appendChild(table, tbody)
  r.appendChild(scroller, table)
  r.appendChild(wrap, scroller)
  wrap

proc renderCliCommand[R, E](r: R; vm: CliReferenceVM; cmd: CliCommandViewModel): E =
  let sec = r.createElement("section")
  r.setAttribute(sec, "class", "docs-cli-command")
  r.setAttribute(sec, "id", cmd.anchorId)
  r.setAttribute(sec, "data-cli-anchor", cmd.anchorId)

  let hdr = r.createElement("div")
  r.setAttribute(hdr, "class", "docs-cli-cmd-header")
  let h2 = r.createElement("h2")
  r.setAttribute(h2, "class", "docs-cli-cmd-title docs-no-ligatures")
  r.appendChild(h2, r.createTextNode(cmd.fullCommand))
  r.appendChild(hdr, h2)
  for al in cmd.aliases:
    r.appendChild(hdr, makeBadge[R, E](r, "docs-badge-optional", "alias: " & al))
  let (sbCls, sbLbl) = stabilityBadge(cmd.stability)
  if sbLbl.len > 0:
    r.appendChild(hdr, makeBadge[R, E](r, sbCls, sbLbl))
  r.appendChild(sec, hdr)

  if cmd.help.len > 0:
    let p = r.createElement("p")
    r.setAttribute(p, "class", "docs-cli-cmd-help")
    appendInlineCode[R, E](r, p, cmd.help)
    r.appendChild(sec, p)

  r.appendChild(sec, renderSynopsisBar[R, E](r, vm, cmd.anchorId))

  if cmd.positionals.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Arguments"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    let tbl = r.createElement("table")
    r.setAttribute(tbl, "class", cliTableClass)
    let thead = r.createElement("thead")
    let htr = r.createElement("tr")
    for h in ["Argument", "Mode", "Description"]:
      addTd[R, E](r, htr, "th", h)
    r.appendChild(thead, htr)
    r.appendChild(tbl, thead)
    let tbody = r.createElement("tbody")
    for pos in cmd.positionals:
      let tr = r.createElement("tr")
      r.setAttribute(tr, "id", pos.anchorId)
      addTd[R, E](r, tr, "td", if pos.spec.placeholder.len > 0: pos.spec.placeholder else: pos.spec.name, "docs-mono")
      let modeTd = r.createElement("td")
      if pos.spec.required: r.appendChild(modeTd, makeBadge[R, E](r, "docs-badge-required", "REQUIRED"))
      else: r.appendChild(modeTd, makeBadge[R, E](r, "docs-badge-optional", "OPTIONAL"))
      if pos.spec.rest: r.appendChild(modeTd, makeBadge[R, E](r, "docs-badge-dir-c2s", "REST"))
      if pos.spec.afterSeparator: r.appendChild(modeTd, makeBadge[R, E](r, "docs-badge-dir-s2c", "AFTER --"))
      r.appendChild(tr, modeTd)
      addTd[R, E](r, tr, "td", pos.spec.help)
      r.appendChild(tbody, tr)
    r.appendChild(tbl, tbody)
    r.appendChild(scroller, tbl)
    r.appendChild(sec, scroller)

  for grp in cmd.localFlagGroups:
    r.appendChild(sec, renderFlagTable[R, E](r, vm, cmd.anchorId, grp))
  for grp in cmd.inheritedFlagGroups:
    r.appendChild(sec, renderFlagTable[R, E](r, vm, cmd.anchorId, grp))

  if cmd.envMatrix.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Environment Variables"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    let tbl = r.createElement("table")
    r.setAttribute(tbl, "class", cliEnvTableClass)
    let thead = r.createElement("thead")
    let htr = r.createElement("tr")
    for h in ["Variable", "Bound Flag", "Config Key", "Precedence", "Default"]:
      addTd[R, E](r, htr, "th", h)
    r.appendChild(thead, htr)
    r.appendChild(tbl, thead)
    let tbody = r.createElement("tbody")
    for row in cmd.envMatrix:
      let tr = r.createElement("tr")
      addTd[R, E](r, tr, "td", row.envVar, "docs-mono")
      addTd[R, E](r, tr, "td", row.flagSpelling, "docs-mono docs-no-ligatures")
      addTd[R, E](r, tr, "td", if row.configKey.len > 0: row.configKey else: "—", "docs-mono")
      addTd[R, E](r, tr, "td", row.precedence)
      let defStr = if not row.hasDefault: "—"
                   elif row.defaultVal.len == 0: "\"\""
                   else: row.defaultVal
      addTd[R, E](r, tr, "td", defStr, "docs-mono")
      r.appendChild(tbody, tr)
    r.appendChild(tbl, tbody)
    r.appendChild(scroller, tbl)
    r.appendChild(sec, scroller)

  if cmd.exitCodeMatrix.len > 0:
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Exit Codes"))
    r.appendChild(sec, h3)
    let scroller = r.createElement("div")
    r.setAttribute(scroller, "class", "docs-ref-table-wrap")
    let tbl = r.createElement("table")
    r.setAttribute(tbl, "class", cliExitTableClass)
    let thead = r.createElement("thead")
    let htr = r.createElement("tr")
    for h in ["Code", "Name", "Meaning", "Recovery"]:
      addTd[R, E](r, htr, "th", h)
    r.appendChild(thead, htr)
    r.appendChild(tbl, thead)
    let tbody = r.createElement("tbody")
    for ex in cmd.exitCodeMatrix:
      let tr = r.createElement("tr")
      let codeTd = r.createElement("td")
      r.appendChild(codeTd, makeBadge[R, E](r, exitBadgeClass(ex.code, ex.severity) & " docs-tabular", "EXIT " & $ex.code))
      r.appendChild(tr, codeTd)
      addTd[R, E](r, tr, "td", ex.name, "docs-mono")
      addTd[R, E](r, tr, "td", ex.meaning)
      addTd[R, E](r, tr, "td", if ex.recovery.len > 0: ex.recovery else: "—")
      r.appendChild(tbody, tr)
    r.appendChild(tbl, tbody)
    r.appendChild(scroller, tbl)
    r.appendChild(sec, scroller)

  if cmd.retiredEntries.len > 0:
    let notice = r.createElement("div")
    r.setAttribute(notice, "class", "docs-cli-retired")
    let h3 = r.createElement("h3")
    r.setAttribute(h3, "class", "docs-ref-subheading")
    r.appendChild(h3, r.createTextNode("Retired Spellings"))
    r.appendChild(notice, h3)
    let ul = r.createElement("ul")
    r.setAttribute(ul, "class", "docs-cli-retired-list")
    for ret in cmd.retiredEntries:
      let li = r.createElement("li")
      r.appendChild(li, r.createTextNode(ret.spelling & " (" & ret.kind & ") -> " & ret.replacement))
      r.appendChild(ul, li)
    r.appendChild(notice, ul)
    r.appendChild(sec, notice)

  sec

proc renderCliRail[R, E](r: R; vm: CliReferenceVM; cmds: seq[CliCommandViewModel]): E =
  let rail = r.createElement("aside")
  r.setAttribute(rail, "class", cliRailClass)
  r.setAttribute(rail, "aria-label", "CLI Examples")
  let shell = vm.selectedShell.val
  let outModes = vm.activeExampleOutputs.val

  for cmd in cmds:
    if cmd.examples.len == 0: continue
    let grp = r.createElement("div")
    r.setAttribute(grp, "class", "docs-cli-example-group")
    r.setAttribute(grp, "data-cli-anchor", cmd.anchorId)
    let hdr = r.createElement("div")
    r.setAttribute(hdr, "class", "docs-ref-rail-title docs-no-ligatures")
    r.appendChild(hdr, r.createTextNode(cmd.fullCommand))
    r.appendChild(grp, hdr)

    for idx, ex in cmd.examples:
      let card = r.createElement("div")
      r.setAttribute(card, "class", "docs-ref-code-card")
      let cardTop = r.createElement("div")
      r.setAttribute(cardTop, "class", "docs-ref-code-card-head")
      let titleSpan = r.createElement("span")
      r.setAttribute(titleSpan, "class", "docs-ref-code-card-label")
      r.appendChild(titleSpan, r.createTextNode(if ex.title.len > 0: ex.title else: "Example " & $(idx + 1)))
      r.appendChild(cardTop, titleSpan)
      let copyKey = "ex:" & cmd.anchorId & ":" & $idx
      let copyBtn = r.createElement("button")
      r.setAttribute(copyBtn, "type", "button")
      r.setAttribute(copyBtn, "class", "docs-ref-btn-copy")
      r.setAttribute(copyBtn, "data-cli-copy", copyKey)
      r.appendChild(copyBtn, r.createTextNode(if vm.copiedId.val == copyKey: "Copied!" else: "Copy"))
      r.appendChild(cardTop, copyBtn)
      r.appendChild(card, cardTop)

      let cmdText =
        if shell == csdPwsh:
          if ex.commandPwsh.len > 0: ex.commandPwsh else: synthesizePwshCommand(ex.commandSh)
        else: ex.commandSh
      let pre = r.createElement("pre")
      r.setAttribute(pre, "class", "docs-ref-code-pre")
      let code = r.createElement("code")
      r.setAttribute(code, "class", "language-" & (if shell == csdPwsh: "pwsh" else: "bash") & " docs-no-ligatures")
      r.appendChild(code, r.createTextNode(cmdText))
      r.appendChild(pre, code)
      r.appendChild(card, pre)

      if ex.output.len > 0 or ex.dryRunOutput.len > 0:
        let mode = outModes.getOrDefault(copyKey, comLive)
        let activeOut = if mode == comDryRun and ex.dryRunOutput.len > 0: ex.dryRunOutput else: ex.output
        if ex.output.len > 0 and ex.dryRunOutput.len > 0:
          let tabs = r.createElement("div")
          r.setAttribute(tabs, "class", "docs-ref-segmented docs-cli-out-tabs")
          r.setAttribute(tabs, "role", "tablist")
          for (m, lbl) in [(comLive, "Live Output"), (comDryRun, "Dry-Run Output")]:
            let b = r.createElement("button")
            r.setAttribute(b, "type", "button")
            r.setAttribute(b, "class", "docs-ref-seg-btn")
            r.setAttribute(b, "role", "tab")
            r.setAttribute(b, "aria-selected", (if mode == m: "true" else: "false"))
            r.setAttribute(b, "data-cli-out-key", copyKey)
            r.setAttribute(b, "data-cli-out-mode", (if m == comDryRun: "dry" else: "live"))
            r.appendChild(b, r.createTextNode(lbl))
            r.appendChild(tabs, b)
          r.appendChild(card, tabs)
        let outPre = r.createElement("pre")
        r.setAttribute(outPre, "class", "docs-cli-output-pre")
        let outCode = r.createElement("code")
        r.appendChild(outCode, r.createTextNode(activeOut))
        r.appendChild(outPre, outCode)
        r.appendChild(card, outPre)
      r.appendChild(grp, card)
    r.appendChild(rail, grp)

  # Shell completion snippets card
  let compDetails = r.createElement("details")
  r.setAttribute(compDetails, "class", "docs-ref-code-card docs-cli-completions")
  let compSum = r.createElement("summary")
  r.setAttribute(compSum, "class", "docs-ref-code-card-head")
  r.appendChild(compSum, r.createTextNode("Shell Completions"))
  r.appendChild(compDetails, compSum)
  for snip in completionSnippetsFor(vm.spec):
    let lbl = r.createElement("div")
    r.setAttribute(lbl, "class", "docs-cli-comp-label")
    r.appendChild(lbl, r.createTextNode(snip.shellLabel))
    r.appendChild(compDetails, lbl)
    let pre = r.createElement("pre")
    r.setAttribute(pre, "class", "docs-ref-code-pre")
    let code = r.createElement("code")
    r.setAttribute(code, "class", "language-" & snip.lang)
    r.appendChild(code, r.createTextNode(snip.code))
    r.appendChild(pre, code)
    r.appendChild(compDetails, pre)
  r.appendChild(rail, compDetails)
  rail

proc renderCliReference*[R, E](r: R; vm: CliReferenceVM;
                               sidebarExtras: proc(nav: E) = nil): E =
  let tree = vm.commandTree.val
  let cmds = vm.visibleCommands.val

  let layout = r.createElement("div")
  r.setAttribute(layout, "class", cliLayoutClass)
  r.setAttribute(layout, "data-ref-kind", "cli")

  if vm.errors.len > 0:
    let err = r.createElement("div")
    r.setAttribute(err, "class", cliErrorClass)
    r.appendChild(err, r.createTextNode("This CLI specification could not be fully parsed: " &
      vm.errors.join("; ")))
    r.appendChild(layout, err)

  r.appendChild(layout, renderCliNav[R, E](r, vm, tree, sidebarExtras))

  let mainCol = r.createElement("div")
  r.setAttribute(mainCol, "class", cliContentClass)

  # Filter bar: search input + scope pills
  let filterBar = r.createElement("div")
  r.setAttribute(filterBar, "class", "docs-ref-filter-bar")
  let searchInput = r.createElement("input")
  r.setAttribute(searchInput, "type", "search")
  r.setAttribute(searchInput, "class", cliSearchClass)
  r.setAttribute(searchInput, "placeholder", "Filter flags & env… (/)")
  r.setAttribute(searchInput, "aria-label", "Filter CLI flags and options")
  r.setAttribute(searchInput, "value", vm.flagQuery.val)
  r.appendChild(filterBar, searchInput)

  let pills = r.createElement("div")
  r.setAttribute(pills, "class", "docs-ref-filter-pills")
  let curScope = vm.flagFilterScope.val
  for s in CliFlagScope:
    let btn = r.createElement("button")
    r.setAttribute(btn, "type", "button")
    r.setAttribute(btn, "class", "docs-ref-pill")
    r.setAttribute(btn, "data-cli-scope", scopeKey(s))
    r.setAttribute(btn, "aria-pressed", (if curScope == s: "true" else: "false"))
    r.appendChild(btn, r.createTextNode(scopeLabel(s)))
    r.appendChild(pills, btn)
  r.appendChild(filterBar, pills)
  r.appendChild(mainCol, filterBar)

  for cmd in cmds:
    r.appendChild(mainCol, renderCliCommand[R, E](r, vm, cmd))
  r.appendChild(layout, mainCol)

  r.appendChild(layout, renderCliRail[R, E](r, vm, cmds))
  layout

# --- SSR string mode (byte-for-byte identical) ----------------------------

proc badgeHtml(cls, label: string): string =
  "<span class=\"docs-badge " & cls & "\">" & escapeHtml(label) & "</span>"

proc cliNavHtml(vm: CliReferenceVM; tree: seq[CliTreeNode];
                sidebarExtrasHtml = ""): string =
  result = "<nav class=\"" & cliNavClass & "\" aria-label=\"CLI commands\">"
  result.add "<div class=\"docs-ref-nav-header\"><span class=\"docs-ref-nav-title\">" &
    escapeHtml(vm.spec.program) & "</span>"
  if vm.spec.version.len > 0:
    result.add "<span class=\"docs-badge docs-badge-optional docs-tabular\">v" &
      escapeHtml(vm.spec.version) & "</span>"
  result.add "</div><ul class=\"docs-cli-tree\" role=\"tree\">"
  for node in tree:
    let curAttr = if node.isActive: " aria-current=\"location\"" else: ""
    let actAttr = if node.isActive: " data-active=\"true\"" else: ""
    result.add "<li class=\"docs-cli-tree-item\" role=\"treeitem\" data-depth=\"" &
      $node.depth & "\"" & curAttr & ">" &
      "<a class=\"docs-cli-tree-link\" href=\"#" & escapeAttr(node.anchorId) &
      "\" data-cli-target=\"" & escapeAttr(node.anchorId) & "\"" & actAttr & ">" &
      "<span class=\"docs-cli-tree-name\">" & escapeHtml(node.name) & "</span>"
    let (sbCls, sbLbl) = stabilityBadge(node.stability)
    if sbLbl.len > 0:
      result.add badgeHtml(sbCls, sbLbl)
    result.add "</a></li>"
  result.add "</ul>" & sidebarExtrasHtml & "</nav>"

proc synopsisBarHtml(vm: CliReferenceVM; cmdAnchor: string): string =
  let syn = liveSynopsisFor(vm, cmdAnchor)
  let shell = vm.selectedShell.val
  result = "<div class=\"" & cliSynopsisClass & "\" data-cli-synopsis=\"" & escapeAttr(cmdAnchor) & "\">"
  result.add "<div class=\"docs-cli-synopsis-bar\">"
  result.add "<div class=\"docs-ref-segmented\" role=\"tablist\" aria-label=\"Shell dialect\">"
  for (dialect, lbl) in [(csdSh, "sh"), (csdPwsh, "pwsh")]:
    let sel = shell == dialect
    result.add "<button type=\"button\" class=\"docs-ref-seg-btn\" role=\"tab\" aria-selected=\"" &
      (if sel: "true" else: "false") & "\" tabindex=\"" & (if sel: "0" else: "-1") &
      "\" data-cli-shell=\"" & lbl & "\">" & lbl & "</button>"
  result.add "</div>"
  let copyId = "syn:" & cmdAnchor
  let copied = vm.copiedId.val == copyId
  result.add "<div class=\"docs-cli-synopsis-actions\">" &
    "<button type=\"button\" class=\"docs-ref-btn-ghost\" data-cli-reset=\"" & escapeAttr(cmdAnchor) & "\">Reset</button>" &
    "<button type=\"button\" class=\"docs-ref-btn-copy\" data-cli-copy=\"" & escapeAttr(copyId) &
    "\" data-copied=\"" & (if copied: "true" else: "false") & "\">" &
    (if copied: "Copied!" else: "Copy") & "</button></div></div>"
  result.add "<pre class=\"docs-cli-synopsis-code\"><code class=\"docs-no-ligatures\">" &
    escapeHtml(syn.commandText) & "</code></pre>"
  if syn.effectiveSideEffects.len > 0:
    result.add "<div class=\"docs-cli-effects\" role=\"status\" aria-live=\"polite\">"
    for note in syn.effectiveSideEffects:
      result.add badgeHtml("docs-badge-dir-c2s", note.message)
    result.add "</div>"
  if syn.conflicts.len > 0:
    result.add "<div class=\"docs-cli-conflict-banner\" role=\"status\" aria-live=\"polite\">"
    for c in syn.conflicts:
      result.add "<p class=\"docs-cli-conflict-msg\">" & escapeHtml(c.message) & "</p>"
    result.add "</div>"
  result.add "</div>"

proc flagTableHtml(vm: CliReferenceVM; cmdAnchor: string; grp: CliFlagGroup): string =
  result = "<div class=\"docs-cli-flag-group\"><h3 class=\"docs-ref-subheading\">" &
    escapeHtml(grp.title) & "</h3><div class=\"docs-ref-table-wrap\"><table class=\"" &
    cliTableClass & "\"><thead><tr><th>Use</th><th>Option</th><th>Type &amp; Default</th><th>Description</th></tr></thead><tbody>"
  let vals = vm.builderValues.val
  for item in grp.params:
    let p = item.spec
    let bv = vals.getOrDefault(builderKey(cmdAnchor, p.name), CliBuilderValue())
    let chkAttr = if bv.enabled: " checked=\"checked\"" else: ""
    result.add "<tr id=\"" & escapeAttr(item.anchorId) & "\" data-cli-param=\"" & escapeAttr(p.name) & "\">"
    result.add "<td class=\"docs-cli-builder-cell\"><input type=\"checkbox\" class=\"docs-cli-builder-check\" aria-label=\"" &
      escapeAttr("Include " & p.name) & "\" data-cli-cmd=\"" & escapeAttr(cmdAnchor) &
      "\" data-cli-param=\"" & escapeAttr(p.name) & "\"" & chkAttr & " /></td>"
    result.add "<td class=\"docs-cli-flag-cell\"><code class=\"docs-cli-flag-spelling docs-no-ligatures\">" &
      escapeHtml(p.spellings.join(", ")) & "</code><div class=\"docs-cli-flag-badges\">"
    if p.required: result.add badgeHtml("docs-badge-required", "REQUIRED")
    if p.inherited: result.add badgeHtml("docs-badge-optional", "INHERITED")
    if p.exclusiveGroup.len > 0: result.add badgeHtml("docs-badge-deprecated", "MUTUALLY EXCLUSIVE")
    if p.stability == csDeprecated: result.add badgeHtml("docs-badge-deprecated", "DEPRECATED")
    elif p.stability == csExperimental: result.add badgeHtml("docs-badge-experimental", "EXPERIMENTAL")
    for ev in p.envVars: result.add badgeHtml("docs-badge-dir-c2s", "ENV: " & ev)
    for eff in p.alsoSets:
      let lbl = if eff.value.len > 0: "ALSO SETS: " & eff.param & "=" & eff.value else: "ALSO SETS: " & eff.param
      result.add badgeHtml("docs-badge-notification", lbl)
    for imp in p.implies:
      let lbl = if imp.value.len > 0: "IMPLIES: " & imp.param & "=" & imp.value else: "IMPLIES: " & imp.param
      result.add badgeHtml("docs-badge-dir-s2c", lbl)
    result.add "</div></td>"
    result.add "<td class=\"docs-cli-type-cell\"><code class=\"docs-cli-type-chip\">" &
      escapeHtml(paramTypeText(p)) & "</code>"
    if p.choices.len > 0:
      result.add "<div class=\"docs-cli-meta-line\">choices: " & escapeHtml(p.choices.join(" | ")) & "</div>"
    if p.hasDefault:
      let defDisp = if p.defaultVal.len == 0: "\"\"" else: p.defaultVal
      result.add "<div class=\"docs-cli-meta-line\">default: " & escapeHtml(defDisp) & "</div>"
    result.add "</td><td>" & escapeHtml(p.help)
    if p.negation.len > 0:
      result.add "<div class=\"docs-cli-meta-line\">Negation: " & escapeHtml(p.negation) & "</div>"
    result.add "</td></tr>"
  result.add "</tbody></table></div></div>"

proc cliCommandHtml(vm: CliReferenceVM; cmd: CliCommandViewModel): string =
  result = "<section class=\"docs-cli-command\" id=\"" & escapeAttr(cmd.anchorId) &
    "\" data-cli-anchor=\"" & escapeAttr(cmd.anchorId) & "\">"
  result.add "<div class=\"docs-cli-cmd-header\"><h2 class=\"docs-cli-cmd-title docs-no-ligatures\">" &
    escapeHtml(cmd.fullCommand) & "</h2>"
  for al in cmd.aliases:
    result.add badgeHtml("docs-badge-optional", "alias: " & al)
  let (sbCls, sbLbl) = stabilityBadge(cmd.stability)
  if sbLbl.len > 0:
    result.add badgeHtml(sbCls, sbLbl)
  result.add "</div>"
  if cmd.help.len > 0:
    result.add "<p class=\"docs-cli-cmd-help\">" & inlineCodeHtml(cmd.help) & "</p>"
  result.add synopsisBarHtml(vm, cmd.anchorId)

  if cmd.positionals.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Arguments</h3><div class=\"docs-ref-table-wrap\"><table class=\"" &
      cliTableClass & "\"><thead><tr><th>Argument</th><th>Mode</th><th>Description</th></tr></thead><tbody>"
    for pos in cmd.positionals:
      let argName = if pos.spec.placeholder.len > 0: pos.spec.placeholder else: pos.spec.name
      result.add "<tr id=\"" & escapeAttr(pos.anchorId) & "\"><td class=\"docs-mono\">" &
        escapeHtml(argName) & "</td><td>"
      if pos.spec.required: result.add badgeHtml("docs-badge-required", "REQUIRED")
      else: result.add badgeHtml("docs-badge-optional", "OPTIONAL")
      if pos.spec.rest: result.add badgeHtml("docs-badge-dir-c2s", "REST")
      if pos.spec.afterSeparator: result.add badgeHtml("docs-badge-dir-s2c", "AFTER --")
      result.add "</td><td>" & escapeHtml(pos.spec.help) & "</td></tr>"
    result.add "</tbody></table></div>"

  for grp in cmd.localFlagGroups:
    result.add flagTableHtml(vm, cmd.anchorId, grp)
  for grp in cmd.inheritedFlagGroups:
    result.add flagTableHtml(vm, cmd.anchorId, grp)

  if cmd.envMatrix.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Environment Variables</h3><div class=\"docs-ref-table-wrap\"><table class=\"" &
      cliEnvTableClass & "\"><thead><tr><th>Variable</th><th>Bound Flag</th><th>Config Key</th><th>Precedence</th><th>Default</th></tr></thead><tbody>"
    for row in cmd.envMatrix:
      let defStr = if not row.hasDefault: "—"
                   elif row.defaultVal.len == 0: "\"\""
                   else: row.defaultVal
      result.add "<tr><td class=\"docs-mono\">" & escapeHtml(row.envVar) &
        "</td><td class=\"docs-mono docs-no-ligatures\">" & escapeHtml(row.flagSpelling) &
        "</td><td class=\"docs-mono\">" & escapeHtml(if row.configKey.len > 0: row.configKey else: "—") &
        "</td><td>" & escapeHtml(row.precedence) &
        "</td><td class=\"docs-mono\">" & escapeHtml(defStr) & "</td></tr>"
    result.add "</tbody></table></div>"

  if cmd.exitCodeMatrix.len > 0:
    result.add "<h3 class=\"docs-ref-subheading\">Exit Codes</h3><div class=\"docs-ref-table-wrap\"><table class=\"" &
      cliExitTableClass & "\"><thead><tr><th>Code</th><th>Name</th><th>Meaning</th><th>Recovery</th></tr></thead><tbody>"
    for ex in cmd.exitCodeMatrix:
      result.add "<tr><td>" & badgeHtml(exitBadgeClass(ex.code, ex.severity) & " docs-tabular", "EXIT " & $ex.code) &
        "</td><td class=\"docs-mono\">" & escapeHtml(ex.name) &
        "</td><td>" & escapeHtml(ex.meaning) &
        "</td><td>" & escapeHtml(if ex.recovery.len > 0: ex.recovery else: "—") & "</td></tr>"
    result.add "</tbody></table></div>"

  if cmd.retiredEntries.len > 0:
    result.add "<div class=\"docs-cli-retired\"><h3 class=\"docs-ref-subheading\">Retired Spellings</h3><ul class=\"docs-cli-retired-list\">"
    for ret in cmd.retiredEntries:
      result.add "<li>" & escapeHtml(ret.spelling & " (" & ret.kind & ") -> " & ret.replacement) & "</li>"
    result.add "</ul></div>"
  result.add "</section>"

proc cliRailHtml(vm: CliReferenceVM; cmds: seq[CliCommandViewModel]): string =
  result = "<aside class=\"" & cliRailClass & "\" aria-label=\"CLI Examples\">"
  let shell = vm.selectedShell.val
  let outModes = vm.activeExampleOutputs.val
  for cmd in cmds:
    if cmd.examples.len == 0: continue
    result.add "<div class=\"docs-cli-example-group\" data-cli-anchor=\"" & escapeAttr(cmd.anchorId) & "\">" &
      "<div class=\"docs-ref-rail-title docs-no-ligatures\">" & escapeHtml(cmd.fullCommand) & "</div>"
    for idx, ex in cmd.examples:
      let copyKey = "ex:" & cmd.anchorId & ":" & $idx
      let title = if ex.title.len > 0: ex.title else: "Example " & $(idx + 1)
      let cmdText =
        if shell == csdPwsh:
          if ex.commandPwsh.len > 0: ex.commandPwsh else: synthesizePwshCommand(ex.commandSh)
        else: ex.commandSh
      result.add "<div class=\"docs-ref-code-card\"><div class=\"docs-ref-code-card-head\">" &
        "<span class=\"docs-ref-code-card-label\">" & escapeHtml(title) & "</span>" &
        "<button type=\"button\" class=\"docs-ref-btn-copy\" data-cli-copy=\"" & escapeAttr(copyKey) & "\">" &
        (if vm.copiedId.val == copyKey: "Copied!" else: "Copy") & "</button></div>"
      result.add "<pre class=\"docs-ref-code-pre\"><code class=\"language-" &
        (if shell == csdPwsh: "pwsh" else: "bash") & " docs-no-ligatures\">" &
        escapeHtml(cmdText) & "</code></pre>"
      if ex.output.len > 0 or ex.dryRunOutput.len > 0:
        let mode = outModes.getOrDefault(copyKey, comLive)
        let activeOut = if mode == comDryRun and ex.dryRunOutput.len > 0: ex.dryRunOutput else: ex.output
        if ex.output.len > 0 and ex.dryRunOutput.len > 0:
          result.add "<div class=\"docs-ref-segmented docs-cli-out-tabs\" role=\"tablist\">"
          for (m, lbl) in [(comLive, "Live Output"), (comDryRun, "Dry-Run Output")]:
            result.add "<button type=\"button\" class=\"docs-ref-seg-btn\" role=\"tab\" aria-selected=\"" &
              (if mode == m: "true" else: "false") & "\" data-cli-out-key=\"" & escapeAttr(copyKey) &
              "\" data-cli-out-mode=\"" & (if m == comDryRun: "dry" else: "live") & "\">" & lbl & "</button>"
          result.add "</div>"
        result.add "<pre class=\"docs-cli-output-pre\"><code>" & escapeHtml(activeOut) & "</code></pre>"
      result.add "</div>"
    result.add "</div>"

  result.add "<details class=\"docs-ref-code-card docs-cli-completions\">" &
    "<summary class=\"docs-ref-code-card-head\">Shell Completions</summary>"
  for snip in completionSnippetsFor(vm.spec):
    result.add "<div class=\"docs-cli-comp-label\">" & escapeHtml(snip.shellLabel) & "</div>" &
      "<pre class=\"docs-ref-code-pre\"><code class=\"language-" & escapeAttr(snip.lang) & "\">" &
      escapeHtml(snip.code) & "</code></pre>"
  result.add "</details></aside>"

proc renderCliReferenceHtml*(vm: CliReferenceVM; sidebarExtrasHtml = ""): string =
  let tree = vm.commandTree.val
  let cmds = vm.visibleCommands.val
  result = "<div class=\"" & cliLayoutClass & "\" data-ref-kind=\"cli\">"
  if vm.errors.len > 0:
    result.add "<div class=\"" & cliErrorClass & "\">This CLI specification could not be fully parsed: " &
      escapeHtml(vm.errors.join("; ")) & "</div>"
  result.add cliNavHtml(vm, tree, sidebarExtrasHtml)
  result.add "<div class=\"" & cliContentClass & "\">"
  result.add "<div class=\"docs-ref-filter-bar\">" &
    "<input type=\"search\" class=\"" & cliSearchClass &
    "\" placeholder=\"Filter flags &amp; env… (/)\" aria-label=\"Filter CLI flags and options\" value=\"" &
    escapeAttr(vm.flagQuery.val) & "\" />" &
    "<div class=\"docs-ref-filter-pills\">"
  let curScope = vm.flagFilterScope.val
  for s in CliFlagScope:
    result.add "<button type=\"button\" class=\"docs-ref-pill\" data-cli-scope=\"" &
      scopeKey(s) & "\" aria-pressed=\"" & (if curScope == s: "true" else: "false") & "\">" &
      scopeLabel(s) & "</button>"
  result.add "</div></div>"
  for cmd in cmds:
    result.add cliCommandHtml(vm, cmd)
  result.add "</div>"
  result.add cliRailHtml(vm, cmds)
  result.add "</div>"
