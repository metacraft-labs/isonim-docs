## isonim-docs Layer 3 — the light/dark/system theme & density ViewModel
## (M2 deliverable 2 + Metacraft 10/10 3-state theme & density upgrade).
##
## Pure data + pure reducers, zero platform/CSS/DOM imports, headless-testable
## on both `nim c` and `nim js`.

type
  Theme* = enum
    thLight
    thDark

  ThemePreference* = enum
    tpSystem
    tpLight
    tpDark

  Density* = enum
    dnComfortable
    dnCompact
    dnSpacious

  ThemeViewModel* = object
    theme*: Theme
    preference*: ThemePreference
    density*: Density

const
  themeStorageKey* = "isonim-docs-theme"
  themeAttrName* = "data-theme"
  densityStorageKey* = "isonim-docs-density"
  densityAttrName* = "data-density"

proc themeToString*(theme: Theme): string =
  case theme
  of thLight: "light"
  of thDark: "dark"

proc themeFromString*(s: string; default: Theme = thLight): Theme =
  case s
  of "dark": thDark
  of "light": thLight
  else: default

proc preferenceToString*(pref: ThemePreference): string =
  case pref
  of tpSystem: "system"
  of tpLight: "light"
  of tpDark: "dark"

proc preferenceFromString*(s: string): ThemePreference =
  case s
  of "light": tpLight
  of "dark": tpDark
  else: tpSystem

proc densityToString*(d: Density): string =
  case d
  of dnComfortable: "comfortable"
  of dnCompact: "compact"
  of dnSpacious: "spacious"

proc densityFromString*(s: string; default: Density = dnComfortable): Density =
  case s
  of "compact": dnCompact
  of "comfortable": dnComfortable
  of "spacious": dnSpacious
  else: default

proc otherTheme*(theme: Theme): Theme =
  case theme
  of thLight: thDark
  of thDark: thLight

proc toggleTheme*(theme: Theme): Theme = otherTheme(theme)

proc toggle*(vm: ThemeViewModel): ThemeViewModel =
  let nextTheme = toggleTheme(vm.theme)
  ThemeViewModel(
    theme: nextTheme,
    preference: (if nextTheme == thDark: tpDark else: tpLight),
    density: vm.density)

proc cyclePreference*(pref: ThemePreference): ThemePreference =
  case pref
  of tpSystem: tpDark
  of tpDark: tpLight
  of tpLight: tpSystem

proc resolveThemePreference*(pref: ThemePreference; prefersDark: bool;
                             prefersLight: bool = false;
                             defaultTheme: Theme = thLight): Theme =
  case pref
  of tpLight: thLight
  of tpDark: thDark
  of tpSystem:
    if defaultTheme == thDark:
      if prefersLight and not prefersDark: thLight
      else: thDark
    else:
      if prefersDark: thDark
      else: thLight

proc resolveInitialTheme*(persisted: string; prefersDark: bool;
                          defaultTheme: Theme = thLight): Theme =
  ## Shared precedence rule: an explicit persisted `"light"`/`"dark"` always
  ## wins over the system default; an empty/unrecognized value falls back to
  ## `prefersDark` (or `thDark` when `defaultTheme == thDark` and no explicit
  ## light preference is persisted).
  if persisted == "light" or persisted == "dark":
    themeFromString(persisted)
  elif defaultTheme == thDark:
    thDark
  elif prefersDark:
    thDark
  else:
    thLight

proc newThemeViewModel*(persisted: string = ""; prefersDark: bool = false;
                        defaultTheme: Theme = thLight;
                        persistedDensity: string = ""): ThemeViewModel =
  ThemeViewModel(
    theme: resolveInitialTheme(persisted, prefersDark, defaultTheme),
    preference: preferenceFromString(persisted),
    density: densityFromString(persistedDensity))

type
  ThemeStorageGet* = proc(key: string): string {.closure.}
  ThemeStorageSet* = proc(key, value: string) {.closure.}
  ThemeStorageRemove* = proc(key: string) {.closure.}

proc readPersistedTheme*(get: ThemeStorageGet): string =
  get(themeStorageKey)

proc persistTheme*(set: ThemeStorageSet; theme: Theme) =
  set(themeStorageKey, themeToString(theme))

proc persistThemePreference*(set: ThemeStorageSet; remove: ThemeStorageRemove;
                             pref: ThemePreference) =
  ## Persists ONLY explicit light/dark choices; `tpSystem` clears the storage
  ## key so OS color-scheme tracking continues across page reloads.
  case pref
  of tpSystem:
    if not remove.isNil: remove(themeStorageKey)
  of tpLight:
    if not set.isNil: set(themeStorageKey, "light")
  of tpDark:
    if not set.isNil: set(themeStorageKey, "dark")

proc readPersistedDensity*(get: ThemeStorageGet): Density =
  densityFromString(get(densityStorageKey))

proc persistDensity*(set: ThemeStorageSet; d: Density) =
  set(densityStorageKey, densityToString(d))
