## isonim-docs Layer 4 — the API reference page frame (M7 deliverable 2).
##
## Wraps `api_reference.renderApiReference`/`renderApiReferenceHtml` in the
## exact same header/nav/main/footer region shape and stable `regionId`
## anchors as `components/markdown_page.renderMarkdownPage` -- reusing
## `shell.nim`'s own class constants and `shell_vm.regionId` -- so a
## `pkApiReference` page carries the identical site chrome (skip link,
## header with search + theme toggle, site nav, footer, search overlay)
## as every other page kind, with the strict three-column API layout as
## its `<main>` body. The tree (`renderApiReferencePage`) and SSR string
## (`renderApiReferencePageHtml`) paths are kept byte-for-byte in
## lock-step, exactly like `markdown_page.nim`.

import ../core/api_reference_vm
import ../core/shell_vm
import ../core/navigation_vm
import ../core/search_vm
import ../core/theme_vm
import ../core/config
import ./shell
import ./navigation_view
import ./api_reference
import ./search_view

proc renderApiReferencePage*[R, E](r: R; pageTitle: string; vm: ApiReferenceViewModel;
                                    navigation: NavigationViewModel = NavigationViewModel();
                                    search: SearchViewModel = SearchViewModel();
                                    theme: ThemeViewModel = ThemeViewModel();
                                    serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                    siteLogo = ""; logoHref = ""; footerHtml = "";
                                    chrome = DocsChrome()): E =
  ## `serverSearch` is the site's search setting (`DocsConfig.search`):
  ## the overlay carries its mode, and in server mode its endpoint and
  ## debounce, as on every other page frame (`shell.renderSiteFrame`).
  ## `siteLogo`/`logoHref`/`footerHtml` and `chrome` are the optional chrome
  ## hooks, rendered as the HTML counterpart below renders them (see
  ## `shell.renderDocsHeader`).
  let frame = r.createElement("div")
  r.setAttribute(frame, "class", frameClass)
  r.appendChild(frame, renderSkipLink[R, E](r))
  r.appendChild(frame, renderDocsHeader[R, E](r, pageTitle, search, theme,
    siteLogo, logoHref, chrome))
  r.appendChild(frame, renderDocsNav[R, E](r, navigation, chrome, theme))

  let mainEl = r.createElement("main")
  r.setAttribute(mainEl, "id", regionId(prMain))
  r.setAttribute(mainEl, "class", mainClass)
  r.setAttribute(mainEl, "tabindex", "-1")
  appendContentTitle[R, E](r, mainEl, pageTitle, chrome)
  r.appendChild(mainEl, renderApiReference[R, E](r, vm))
  r.appendChild(frame, mainEl)

  ## Prev/next pagination at the bottom of the content column (sibling after
  ## `.docs-main`), matching the other page frames.
  r.appendChild(frame, renderAdjacent[R, E](r, navigation.previous, navigation.next))
  appendNeedHelp[R, E](r, frame, chrome)
  r.appendChild(frame, renderDocsFooter[R, E](r, footerHtml))

  r.appendChild(frame, renderSearchOverlay[R, E](r, SearchViewModel(),
    search = serverSearch))
  frame

proc renderApiReferencePageHtml*(pageTitle: string; vm: ApiReferenceViewModel;
                                  navigation: NavigationViewModel = NavigationViewModel();
                                  search: SearchViewModel = SearchViewModel();
                                  theme: ThemeViewModel = ThemeViewModel();
                                  serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                  siteLogo = ""; logoHref = ""; footerHtml = "";
                                  chrome = DocsChrome()): string =
  ## `serverSearch` is the site's search setting (`DocsConfig.search`):
  ## the overlay carries its mode, and in server mode its endpoint and
  ## debounce, as on every other page frame (`shell.renderSiteFrame`).
  ## M3 optional chrome hooks (see `shell.renderDocsHeaderHtml`/
  ## `renderDocsFooterHtml`) -- empty by default, byte-for-byte pre-M3.
  ## `chrome` is the metacraft-theme-parity M1 bundle -- a default
  ## `DocsChrome()` renders every new hook as nothing (byte-for-byte pre-M1).
  "<div class=\"" & frameClass & "\">" &
    renderSkipLinkHtml() &
    renderDocsHeaderHtml(pageTitle, search, theme, siteLogo, logoHref, chrome) &
    "<nav id=\"" & regionId(prNav) & "\" class=\"" & navClass & "\">" &
      renderNavigationHtml(navigation, renderSidebarExtrasHtml(chrome, theme)) & "</nav>" &
    "<main id=\"" & regionId(prMain) & "\" class=\"" & mainClass & "\" tabindex=\"-1\">" &
      renderContentTitleHtml(pageTitle, chrome) &
      renderApiReferenceHtml(vm) &
    "</main>" &
    renderAdjacentHtml(navigation.previous, navigation.next) &
    renderNeedHelpHtml(chrome) &
    renderDocsFooterHtml(footerHtml) &
    renderSearchOverlayHtml(SearchViewModel(), search = serverSearch) &
  "</div>"

# --- Full-bleed `lkReference` reactive `ApiReferenceVM` page frame --------

proc renderApiReferencePage*[R, E](r: R; pageTitle: string; vm: ApiReferenceVM;
                                    search: SearchViewModel = SearchViewModel();
                                    theme: ThemeViewModel = ThemeViewModel();
                                    serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                    siteLogo = ""; logoHref = ""; footerHtml = "";
                                    chrome = DocsChrome()): E =
  let frame = r.createElement("div")
  r.setAttribute(frame, "class", frameClass & " " & frameReferenceClass)
  r.appendChild(frame, renderSkipLink[R, E](r))
  r.appendChild(frame, renderDocsHeader[R, E](r, pageTitle, search, theme,
    siteLogo, logoHref, chrome))

  let mainEl = r.createElement("main")
  r.setAttribute(mainEl, "id", regionId(prMain))
  r.setAttribute(mainEl, "class", mainClass & " " & mainReferenceClass)
  r.setAttribute(mainEl, "tabindex", "-1")
  r.appendChild(mainEl, renderApiReference[R, E](r, vm,
    sidebarExtrasOf[R, E](r, chrome, theme)))
  r.appendChild(frame, mainEl)

  r.appendChild(frame, renderDocsFooter[R, E](r, footerHtml))
  r.appendChild(frame, renderSearchOverlay[R, E](r, SearchViewModel(),
    search = serverSearch))
  frame

proc renderApiReferencePageHtml*(pageTitle: string; vm: ApiReferenceVM;
                                  search: SearchViewModel = SearchViewModel();
                                  theme: ThemeViewModel = ThemeViewModel();
                                  serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                  siteLogo = ""; logoHref = ""; footerHtml = "";
                                  chrome = DocsChrome()): string =
  "<div class=\"" & frameClass & " " & frameReferenceClass & "\">" &
    renderSkipLinkHtml() &
    renderDocsHeaderHtml(pageTitle, search, theme, siteLogo, logoHref, chrome) &
    "<main id=\"" & regionId(prMain) & "\" class=\"" & mainClass & " " & mainReferenceClass &
      "\" tabindex=\"-1\">" &
      renderApiReferenceHtml(vm, renderSidebarExtrasHtml(chrome, theme)) &
    "</main>" &
    renderDocsFooterHtml(footerHtml) &
    renderSearchOverlayHtml(SearchViewModel(), search = serverSearch) &
  "</div>"
