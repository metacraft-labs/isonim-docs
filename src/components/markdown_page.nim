## isonim-docs Layer 4 — the markdown page frame (M2 deliverable 4).
##
## Wraps `markdown_view.renderMarkdownBody`/`renderMarkdownBodyHtml` in
## the exact same header/nav/main/footer region shape and stable
## `regionId` anchors as `components/shell.renderSiteFrame` -- reusing
## `shell.nim`'s own class constants and `shell_vm.regionId` rather than
## redefining them -- so a `pkMarkdown` page looks structurally identical
## to an M0/M1 `pkDoc`/`pkIndex` page except for its body content. Built
## directly against the generic renderer backend API
## (`createElement`/`appendChild`/`setAttribute`/`createTextNode`) rather
## than the `ui` DSL, matching `markdown_view.nim`'s own style: the
## body's dynamic block list has to be assembled with `r.appendChild` in
## a loop either way (see that module's docstring), so composing the
## whole frame the same direct way keeps one style throughout instead of
## mixing it with the DSL for the static header/nav/footer chrome.

import isonim/ssr/escape
import isonim/content/markdown
import ../core/shell_vm
import ../core/navigation_vm
import ../core/search_vm
import ../core/theme_vm
import ../core/config
import ../core/base_path
import ./shell
import ./navigation_view
import ./markdown_view
import ./search_view
import ./theme_toggle

proc renderMinimalMarkdownPage*[R, E](r: R; pageTitle: string; blocks: seq[Block];
                                       siteLogo = ""; logoHref = "";
                                       hostLinks = false): E =
  ## The minimal-chrome (auth-style) page frame: a logo-only top bar and a
  ## single centered card holding the page `<h1>` + the markdown body -- no
  ## sidebar, no header nav, no TOC, no prev/next pager, no footer, no search
  ## overlay (WebFlow's `.section-fullpage` sign-in layout). Opted into per page
  ## via `layout: minimal` front matter (threaded by `main_web.buildRouteApp`);
  ## every other page keeps the full `renderMarkdownPage` chrome below.
  ## With `hostLinks` (`DocsChrome.hostLinks`) a configured `logoHref` is the
  ## host's link and carries `base_path.hostLinkAttr`, as in
  ## `renderMinimalMarkdownPageHtml`, so a client's base-path pass keeps its
  ## URL as the build's pass does; the fallback `/` is the docs root.
  let frame = r.createElement("div")
  r.setAttribute(frame, "class", frameClass & " " & frameMinimalClass)
  r.appendChild(frame, renderSkipLink[R, E](r))

  let navEl = r.createElement("nav")
  r.setAttribute(navEl, "class", minimalNavClass)
  if siteLogo.len > 0:
    let a = r.createElement("a")
    r.setAttribute(a, "class", logoLinkClass)
    r.setAttribute(a, "href", (if logoHref.len > 0: logoHref else: "/"))
    if hostLinks and logoHref.len > 0:
      r.setAttribute(a, hostLinkAttr, "")
    let img = r.createElement("img")
    r.setAttribute(img, "class", logoClass)
    r.setAttribute(img, "src", siteLogo)
    r.setAttribute(img, "alt", pageTitle)
    r.appendChild(a, img)
    r.appendChild(navEl, a)
  r.appendChild(frame, navEl)

  let mainEl = r.createElement("main")
  r.setAttribute(mainEl, "id", regionId(prMain))
  r.setAttribute(mainEl, "class", mainClass & " " & mainMinimalClass)
  r.setAttribute(mainEl, "tabindex", "-1")
  let card = r.createElement("div")
  r.setAttribute(card, "class", minimalCardClass)
  let h1 = r.createElement("h1")
  r.setAttribute(h1, "class", contentTitleClass)
  r.appendChild(h1, r.createTextNode(pageTitle))
  r.appendChild(card, h1)
  r.appendChild(card, renderMarkdownBody[R, E](r, blocks))
  r.appendChild(mainEl, card)
  r.appendChild(frame, mainEl)
  frame

proc renderMarkdownPage*[R, E](r: R; pageTitle: string; blocks: seq[Block];
                                navigation: NavigationViewModel = NavigationViewModel();
                                search: SearchViewModel = SearchViewModel();
                                theme: ThemeViewModel = ThemeViewModel();
                                serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                                siteLogo = ""; logoHref = ""; minimal = false;
                                hostLinks = false): E =
  ## `serverSearch` is the site's search setting (`DocsConfig.search`):
  ## the overlay carries its mode, and in server mode its endpoint and
  ## debounce, as on every other page frame (`shell.renderSiteFrame`).
  ## `hostLinks` marks the minimal frame's configured logo link as the
  ## host's (`renderMinimalMarkdownPage`).
  if minimal:
    return renderMinimalMarkdownPage[R, E](r, pageTitle, blocks, siteLogo, logoHref,
                                           hostLinks)
  let frame = r.createElement("div")
  r.setAttribute(frame, "class", frameClass)
  r.appendChild(frame, renderSkipLink[R, E](r))

  let header = r.createElement("header")
  r.setAttribute(header, "id", regionId(prHeader))
  r.setAttribute(header, "class", headerClass)
  let h1 = r.createElement("h1")
  r.setAttribute(h1, "class", titleClass)
  r.appendChild(h1, r.createTextNode(pageTitle))
  r.appendChild(header, h1)
  r.appendChild(header, renderSearchBox[R, E](r, search))
  r.appendChild(header, renderThemeToggle[R, E](r, theme))
  r.appendChild(frame, header)

  let navEl = r.createElement("nav")
  r.setAttribute(navEl, "id", regionId(prNav))
  r.setAttribute(navEl, "class", navClass)
  r.appendChild(navEl, renderNavigation[R, E](r, navigation))
  r.appendChild(frame, navEl)

  ## metacraft-theme-parity M6: a LANDING page (its body carries a `:::hero`)
  ## gets the wider content column (`mainWideClass`) and DROPS the prev/next
  ## pager -- a landing is not part of a linear article sequence, and the
  ## WebFlow home has none. Derived from `blocks` so this path and the
  ## SSR-string one stay byte-identical. A normal (non-hero) page is untouched.
  let landing = pageHasHero(blocks)
  let mainEl = r.createElement("main")
  r.setAttribute(mainEl, "id", regionId(prMain))
  r.setAttribute(mainEl, "class", if landing: mainClass & " " & mainWideClass else: mainClass)
  r.setAttribute(mainEl, "tabindex", "-1")
  r.appendChild(mainEl, renderMarkdownBody[R, E](r, blocks))
  r.appendChild(frame, mainEl)

  ## Prev/next pagination sits at the BOTTOM of the content column (a sibling
  ## after `.docs-main`), matching normal docs UX, rather than inside the nav
  ## region above the H1 -- but never on a landing page (see above).
  if not landing:
    r.appendChild(frame, renderAdjacent[R, E](r, navigation.previous, navigation.next))

  let footerEl = r.createElement("footer")
  r.setAttribute(footerEl, "id", regionId(prFooter))
  r.setAttribute(footerEl, "class", footerClass)
  r.appendChild(frame, footerEl)

  ## M5 deliverable 2: the keyboard-triggered search overlay (see
  ## `components/shell.renderSiteFrame`) -- last child of the frame.
  r.appendChild(frame, renderSearchOverlay[R, E](r, SearchViewModel(),
    search = serverSearch))

  frame

proc renderMinimalMarkdownPageHtml*(pageTitle: string; blocks: seq[Block];
                                     siteLogo = ""; logoHref = "";
                                     hostLinks = false): string =
  ## SSR string-mode counterpart to `renderMinimalMarkdownPage`: the minimal
  ## auth-style frame (logo-only top bar + a centered card with the page `<h1>`
  ## and the markdown body), with none of the docs chrome (sidebar, header nav,
  ## TOC, pager, footer, search overlay). Kept structurally in lock-step with
  ## the MockRenderer path above. With `hostLinks` (`DocsChrome.hostLinks`) a
  ## configured `logoHref` is the host's link and is marked as such; the
  ## fallback `/` is the docs root and is not.
  var logoHtml = ""
  if siteLogo.len > 0:
    logoHtml = "<a class=\"" & logoLinkClass & "\" href=\"" &
      escapeAttr(if logoHref.len > 0: logoHref else: "/") & "\"" &
      hostLinkMarker(hostLinks and logoHref.len > 0) & ">" &
      "<img class=\"" & logoClass & "\" src=\"" & escapeAttr(siteLogo) &
      "\" alt=\"" & escapeAttr(pageTitle) & "\" /></a>"
  "<div class=\"" & frameClass & " " & frameMinimalClass & "\">" &
    renderSkipLinkHtml() &
    "<nav class=\"" & minimalNavClass & "\">" & logoHtml & "</nav>" &
    "<main id=\"" & regionId(prMain) & "\" class=\"" & mainClass & " " & mainMinimalClass &
      "\" tabindex=\"-1\">" &
      "<div class=\"" & minimalCardClass & "\">" &
        "<h1 class=\"" & contentTitleClass & "\">" & escapeHtml(pageTitle) & "</h1>" &
        renderMarkdownBodyHtml(blocks) &
      "</div>" &
    "</main>" &
  "</div>"

proc renderMarkdownPageHtml*(pageTitle: string; blocks: seq[Block];
                              navigation: NavigationViewModel = NavigationViewModel();
                              search: SearchViewModel = SearchViewModel();
                              theme: ThemeViewModel = ThemeViewModel();
                              serverSearch: ServerSearchConfig = defaultServerSearchConfig();
                              siteLogo = ""; logoHref = ""; footerHtml = "";
                              chrome = DocsChrome(); minimal = false): string =
  ## `serverSearch` is the site's search setting (`DocsConfig.search`):
  ## the overlay carries its mode, and in server mode its endpoint and
  ## debounce, as on every other page frame (`shell.renderSiteFrame`).
  ## `siteLogo`/`logoHref`/`footerHtml` are the M3 optional chrome hooks,
  ## threaded from `DocsConfig` by the SSR entry; empty by default so the
  ## header/footer stay byte-for-byte the pre-M3 markup (see
  ## `shell.renderDocsHeaderHtml`/`renderDocsFooterHtml`). `chrome` is the
  ## metacraft-theme-parity M1 bundle -- a default `DocsChrome()` renders every
  ## new hook (header nav, sidebar social + pill toggle, content `<h1>` +
  ## last-updated, need-help block) as nothing, so the page stays byte-for-byte
  ## pre-M1.
  ## metacraft-theme-parity M6: a LANDING page (its body carries a `:::hero`)
  ## renders the `<main>` with the extra `mainWideClass` (wider content column)
  ## and OMITS the prev/next pager -- kept in lock-step with the MockRenderer
  ## `renderMarkdownPage` above by deriving both from `blocks`. A normal
  ## (non-hero) page's `<main>` and pager are byte-for-byte the pre-M6 markup.
  ## `minimal` (opt-in via `layout: minimal` front matter) renders the
  ## auth-style minimal frame instead; a default `false` keeps every page on
  ## the full-chrome path below, byte-for-byte unchanged.
  if minimal:
    return renderMinimalMarkdownPageHtml(pageTitle, blocks, siteLogo, logoHref,
                                         chrome.hostLinks)
  let landing = pageHasHero(blocks)
  let mainCls = if landing: mainClass & " " & mainWideClass else: mainClass
  "<div class=\"" & frameClass & "\">" &
    renderSkipLinkHtml() &
    renderDocsHeaderHtml(pageTitle, search, theme, siteLogo, logoHref, chrome) &
    "<nav id=\"" & regionId(prNav) & "\" class=\"" & navClass & "\">" &
      renderNavigationHtml(navigation, renderSidebarExtrasHtml(chrome, theme)) & "</nav>" &
    "<main id=\"" & regionId(prMain) & "\" class=\"" & mainCls & "\" tabindex=\"-1\">" &
      renderContentTitleHtml(pageTitle, chrome) &
      renderMarkdownBodyHtml(blocks) &
    "</main>" &
    (if landing: "" else: renderAdjacentHtml(navigation.previous, navigation.next)) &
    renderNeedHelpHtml(chrome) &
    renderDocsFooterHtml(footerHtml) &
    renderSearchOverlayHtml(SearchViewModel(), search = serverSearch) &
  "</div>"
