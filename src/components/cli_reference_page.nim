## isonim-docs Layer 4 — CLI reference page frame (`cli_reference_page.nim`).
##
## Uses the full-bleed `.docs-frame.docs-frame--reference` breakout (`lkReference`):
## keeps the sticky 54px `.docs-header` (site nav + global search + theme toggle)
## and lets `.docs-ref-layout` own the full three-column viewport cleanly.
## Emits an optional strict-CSP inert `<script type="application/json" class="docs-ref-data" data-ref-kind="cli">`
## data island for static MPA hydration.

import std/strutils
import ../core/cli_reference_vm
import ../core/shell_vm
import ../core/search_vm
import ../core/theme_vm
import ../core/config
import ./shell
import ./cli_reference
import ./search_view

proc safeJsonScriptBody(raw: string): string =
  raw.replace("</", "<\\/")

proc renderCliReferencePage*[R, E](r: R; pageTitle: string; vm: CliReferenceVM;
                                   search: SearchViewModel = SearchViewModel();
                                   theme: ThemeViewModel = ThemeViewModel();
                                   serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                   siteLogo = ""; logoHref = ""; footerHtml = "";
                                   chrome = DocsChrome();
                                   rawSpecJson = ""): E =
  let frame = r.createElement("div")
  r.setAttribute(frame, "class", frameClass & " " & frameReferenceClass)
  r.appendChild(frame, renderSkipLink[R, E](r))
  r.appendChild(frame, renderDocsHeader[R, E](r, pageTitle, search, theme,
    siteLogo, logoHref, chrome))

  let mainEl = r.createElement("main")
  r.setAttribute(mainEl, "id", regionId(prMain))
  r.setAttribute(mainEl, "class", mainClass & " " & mainReferenceClass)
  r.setAttribute(mainEl, "tabindex", "-1")
  r.appendChild(mainEl, renderCliReference[R, E](r, vm,
    sidebarExtrasOf[R, E](r, chrome, theme)))
  if rawSpecJson.len > 0:
    let island = r.createElement("script")
    r.setAttribute(island, "type", "application/json")
    r.setAttribute(island, "class", "docs-ref-data")
    r.setAttribute(island, "data-ref-kind", "cli")
    r.appendChild(island, r.createTextNode(safeJsonScriptBody(rawSpecJson)))
    r.appendChild(mainEl, island)
  r.appendChild(frame, mainEl)

  r.appendChild(frame, renderDocsFooter[R, E](r, footerHtml))
  r.appendChild(frame, renderSearchOverlay[R, E](r, SearchViewModel(), search = serverSearch))
  frame

proc renderCliReferencePageHtml*(pageTitle: string; vm: CliReferenceVM;
                                 search: SearchViewModel = SearchViewModel();
                                 theme: ThemeViewModel = ThemeViewModel();
                                 serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                 siteLogo = ""; logoHref = ""; footerHtml = "";
                                 chrome = DocsChrome();
                                 rawSpecJson = ""): string =
  let islandHtml =
    if rawSpecJson.len > 0:
      "<script type=\"application/json\" class=\"docs-ref-data\" data-ref-kind=\"cli\">" &
        safeJsonScriptBody(rawSpecJson) & "</script>"
    else: ""
  "<div class=\"" & frameClass & " " & frameReferenceClass & "\">" &
    renderSkipLinkHtml() &
    renderDocsHeaderHtml(pageTitle, search, theme, siteLogo, logoHref, chrome) &
    "<main id=\"" & regionId(prMain) & "\" class=\"" & mainClass & " " & mainReferenceClass &
      "\" tabindex=\"-1\">" &
      renderCliReferenceHtml(vm, renderSidebarExtrasHtml(chrome, theme)) &
      islandHtml &
    "</main>" &
    renderDocsFooterHtml(footerHtml) &
    renderSearchOverlayHtml(SearchViewModel(), search = serverSearch) &
  "</div>"
