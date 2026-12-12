## Tier 1 + Tier 2 dual-target suite for the flagship `metacraft` DTCG theme,
## automated WCAG 2.1 AA/AAA contrast gate, 3-state `ThemePreference`,
## `Density` tokens, and `:root[data-theme=...]` scoping (`nim c -r` & `nim js -r`).

import std/[unittest, strutils]
import ../../src/core/theme_vm
import ../../src/core/metacraft_theme
import ../../src/components/theme_toggle

suite "Metacraft 10/10 DTCG theme & WCAG 2.1 contrast gate (Tier 1, dual-target)":
  test "metacraft DTCG token layer loads and resolves every bkToken cleanly":
    let css = metacraftTokensCss(defaultMode = thDark)
    check css.contains("@font-face")
    check css.contains("--docs-bg: #161616;")
    check css.contains("--docs-bg: #f8f6f2;")
    check css.contains("color-scheme: dark;")
    check css.contains("color-scheme: light;")
    # Scoped to :root so <button class="docs-theme-toggle" data-theme="light"> never clobbers its own vars
    check css.contains(":root[data-theme=\"light\"]")
    check css.contains(":root[data-theme=\"dark\"]")
    check css.contains("[data-density=\"compact\"]")
    check css.contains("[data-density=\"spacious\"]")

  test "automated WCAG 2.1 contrast audit passes 100% of dark and light token pairs":
    let failures = verifyMetacraftContrast()
    check failures.len == 0

  test "3-state ThemePreference & Density reducers resolve deterministically":
    check resolveThemePreference(tpSystem, prefersDark = true) == thDark
    check resolveThemePreference(tpSystem, prefersDark = false) == thLight
    check resolveThemePreference(tpSystem, prefersDark = false, defaultTheme = thDark) == thDark
    check resolveThemePreference(tpSystem, prefersDark = false, prefersLight = true, defaultTheme = thDark) == thLight
    check resolveThemePreference(tpLight, prefersDark = true) == thLight
    check resolveThemePreference(tpDark, prefersDark = false) == thDark
    check preferenceFromString("system") == tpSystem
    check preferenceFromString("dark") == tpDark
    check preferenceFromString("light") == tpLight
    check densityFromString("compact") == dnCompact
    check densityFromString("spacious") == dnSpacious
    check densityFromString("unknown") == dnComfortable
    check densityToString(dnCompact) == "compact"

  test "dark-primary themeBootstrapScriptBody restores dark default and density":
    let script = themeBootstrapScriptBody(defaultTheme = thDark, restoreDensity = true)
    check script.contains("prefers-color-scheme: light")
    check script.contains(densityStorageKey)
    check script.contains(densityAttrName)
