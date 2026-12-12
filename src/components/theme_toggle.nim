## isonim-docs Layer 2 — rendering for the theme ViewModel
## (`src/core/theme_vm.nim`, M2 deliverable 2 + Metacraft 10/10 upgrade).

import isonim/ssr/escape
import ../core/theme_vm

const
  themeToggleClass* = "docs-theme-toggle"
  themeToggleId* = "docs-theme-toggle"
  themeToggleLabel* = "Toggle color theme"

proc toggleAriaLabel(theme: Theme): string =
  "Switch to " & themeToString(otherTheme(theme)) & " theme"

proc toggleGlyph(theme: Theme): string =
  case theme
  of thLight: "☀"
  of thDark: "☽"

proc renderThemeToggle*[R, E](r: R; vm: ThemeViewModel): E =
  let btn = r.createElement("button")
  r.setAttribute(btn, "type", "button")
  r.setAttribute(btn, "id", themeToggleId)
  r.setAttribute(btn, "class", themeToggleClass)
  r.setAttribute(btn, "data-theme", themeToString(vm.theme))
  r.setAttribute(btn, "aria-pressed", (if vm.theme == thDark: "true" else: "false"))
  r.setAttribute(btn, "aria-label", toggleAriaLabel(vm.theme))
  r.appendChild(btn, r.createTextNode(toggleGlyph(vm.theme)))
  btn

proc renderThemeToggleHtml*(vm: ThemeViewModel): string =
  "<button type=\"button\" id=\"" & themeToggleId & "\" class=\"" & themeToggleClass &
    "\" data-theme=\"" & themeToString(vm.theme) &
    "\" aria-pressed=\"" & (if vm.theme == thDark: "true" else: "false") &
    "\" aria-label=\"" & escapeAttr(toggleAriaLabel(vm.theme)) & "\">" &
    escapeHtml(toggleGlyph(vm.theme)) & "</button>"

const themeBootstrapScriptId* = "docs-theme-bootstrap"

proc escapeJsString(s: string): string =
  result.add '\''
  for c in s:
    case c
    of '\'': result.add "\\'"
    of '\\': result.add "\\\\"
    else: result.add c
  result.add '\''

proc themeBootstrapScriptBody*(): string =
  ## Preserves M2 / M12 CSP-hashed byte-identical bootstrap script body.
  "(function(){try{" &
    "var k=" & escapeJsString(themeStorageKey) & ";" &
    "var a=" & escapeJsString(themeAttrName) & ";" &
    "var t=localStorage.getItem(k);" &
    "if(t!=='light'&&t!=='dark'){" &
    "t=(window.matchMedia&&window.matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light';" &
    "}" &
    "document.documentElement.setAttribute(a,t);" &
    "}catch(e){}})();"

proc themeBootstrapScriptBody*(defaultTheme: Theme; restoreDensity: bool = true): string =
  ## Metacraft 10/10 zero-FOUC bootstrap supporting dark-primary default and
  ## `data-density` restoration from `localStorage["isonim-docs-density"]`.
  let fallbackExpr =
    if defaultTheme == thDark:
      "(window.matchMedia&&window.matchMedia('(prefers-color-scheme: light)').matches)?'light':'dark'"
    else:
      "(window.matchMedia&&window.matchMedia('(prefers-color-scheme: dark)').matches)?'dark':'light'"
  result = "(function(){try{" &
    "var k=" & escapeJsString(themeStorageKey) & ";" &
    "var a=" & escapeJsString(themeAttrName) & ";" &
    "var t=localStorage.getItem(k);" &
    "if(t!=='light'&&t!=='dark'){t=" & fallbackExpr & ";}" &
    "document.documentElement.setAttribute(a,t);"
  if restoreDensity:
    result.add "var dk=" & escapeJsString(densityStorageKey) & ";" &
      "var da=" & escapeJsString(densityAttrName) & ";" &
      "var d=localStorage.getItem(dk);" &
      "if(d==='compact'||d==='comfortable'||d==='spacious'){document.documentElement.setAttribute(da,d);}"
  result.add "}catch(e){}})();"

proc renderThemeBootstrapHtml*(): string =
  "<script id=\"" & themeBootstrapScriptId & "\">" &
    themeBootstrapScriptBody() & "</script>"
