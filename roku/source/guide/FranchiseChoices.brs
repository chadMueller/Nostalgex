' The viewer's franchise switches, shared by the library load and Settings.
'
' Copyright (c) 2024 Chad Mueller / Muell Haus Inc. (Nostalgex), MIT License.
' Port copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Source: upstream Nostalgex/App/AppState+Franchises.swift
' (recordFranchiseChoice, isStockFranchiseOn) and FranchiseDictionary.isOn.

' The stock FRANCHISES package in channels.json (AppState.franchisesBundleID).
function NxFranchisesBundleID() as String
    return "franchises"
end function

' The viewer's explicit choices: { enabled, disabled, frozen }, each a
' case-sensitive set of stable ids. Kept as two lists, as upstream keeps
' nostalgex_enabled_franchises and nostalgex_disabled_franchises, so a
' default-on franchise switched off stays off. `frozen` holds the ids in
' `enabled` that only the one-time former-defaults freeze wrote: a viewer's
' own toggle takes an id out of it.
function NxFranchiseChoices(enabledList as Dynamic, disabledList as Dynamic, frozenList = invalid as Dynamic) as Object
    en = {}
    en.SetModeCaseSensitive()
    for each id in NxList(enabledList)
        if NxIsString(id) then en[id] = true
    end for
    dis = {}
    dis.SetModeCaseSensitive()
    for each id in NxList(disabledList)
        if NxIsString(id) then dis[id] = true
    end for
    fz = {}
    fz.SetModeCaseSensitive()
    for each id in NxList(frozenList)
        if NxIsString(id) then fz[id] = true
    end for
    return { enabled: en, disabled: dis, frozen: fz }
end function

' recordFranchiseChoice: an explicit on or off.
sub NxFranchiseRecordChoice(choices as Object, id as String, isOn as Boolean)
    choices.frozen.Delete(id)
    if isOn then
        choices.enabled[id] = true
        choices.disabled.Delete(id)
    else
        choices.enabled.Delete(id)
        choices.disabled[id] = true
    end if
end sub

' Sorted id lists, the form they're saved in.
function NxFranchiseChoiceLists(choices as Object) as Object
    en = []
    for each k in choices.enabled
        en.Push(k)
    end for
    en.Sort()
    dis = []
    for each k in choices.disabled
        dis.Push(k)
    end for
    dis.Sort()
    fz = []
    for each k in choices.frozen
        fz.Push(k)
    end for
    fz.Sort()
    return { enabled: en, disabled: dis, frozen: fz }
end function

' isStockFranchiseOn: a stock classic is on unless the viewer switched it off.
function NxStockFranchiseOn(id as String, choices as Object) as Boolean
    if choices.enabled.DoesExist(id) then return true
    if choices.disabled.DoesExist(id) then return false
    return true
end function

' A stock classic's switch as the guide and Settings read it. `short`: the
' library cannot fill 12 hours of it. Then the rule is the default and only
' the viewer's own choice to switch it on airs it (Chad, 2026-12-09): one the
' viewer never touched, or that only the old default or the one-time freeze had
' on (`frozen`), is off. A long classic is as it was.
function NxStockFranchiseSwitchedOn(id as String, choices as Object, short as Boolean) as Boolean
    if not short then return NxStockFranchiseOn(id, choices)
    if choices.disabled.DoesExist(id) then return false
    if choices.frozen.DoesExist(id) then return false
    return choices.enabled.DoesExist(id)
end function

' The switches saved on the TV (Settings writes them, the library load reads
' them). Nothing saved is no choices; ParseJson("") logs an error, so it is
' skipped.
function NxSavedFranchiseChoices() as Object
    return NxFranchiseChoicesIn(NxRegSection("guide"))
end function

' The same from any store with Read (a registry section, or a test's).
function NxFranchiseChoicesIn(reg as Object) as Object
    lists = []
    for each key in ["franchisesOn", "franchisesOff", "franchisesFrozen"]
        raw = reg.Read(key)
        parsed = invalid
        if raw <> "" then parsed = ParseJson(raw)
        lists.Push(parsed)
    end for
    return NxFranchiseChoices(lists[0], lists[1], lists[2])
end function

' ── Static numbers and the 1.0.36 defaults ──────────────────────────────────

' The franchise channels' remembered numbers, { key: number } (the keys are
' the pool's: "f:<stable id>" for a found franchise, "c:<id>" for a server
' collection), saved as `key=number` strings like the Apple TV's
' nostalgex_franchise_numbers. Nothing saved is an empty map, which numbers
' the pool A to Z.
function NxSavedFranchiseNumbers() as Object
    return NxFranchiseNumbersIn(NxRegSection("guide"))
end function

function NxFranchiseNumbersIn(reg as Object) as Object
    raw = reg.Read("franchiseNumbers")
    parsed = invalid
    if raw <> "" then parsed = ParseJson(raw)
    return NxFranchiseDecodeNumberMap(parsed)
end function

sub NxSaveFranchiseNumbers(map as Object)
    NxSaveFranchiseNumbersIn(NxRegSection("guide"), map)
end sub

sub NxSaveFranchiseNumbersIn(reg as Object, map as Object)
    reg.Write("franchiseNumbers", FormatJson(NxFranchiseEncodeNumberMap(map)))
    reg.Flush()
end sub

' An install from before 1.0.36 that has not frozen its franchise numbers
' yet. Until the first build that has its franchises freezes them, every
' franchise keeps the old gate (3+ films), so the 12 hour rule never takes
' away a channel the viewer already has (AppState.franchiseNumbersAwaitFreeze).
function NxFranchiseAwaitFreeze() as Boolean
    return NxRegSection("guide").Read("franchiseAwait") = "1"
end function

' What a build does with the static numbers, once it has numbered the pool:
' "freeze" (an install awaiting its freeze, a build that has its franchises:
' remember today's numbers and end the wait), "wait" (it awaits its freeze but
' this build lacks the enrichment, so a franchise found only through TMDB is
' missing: freezing now would number a lineup without it, and the rebuild
' after the rows would hold it to the 12 hour gate and take it from a viewer
' who has it on; the build keeps every franchise it finds, the wait goes on),
' "save" (numbers changed since they were frozen), "none". `enriched` is
' whether this build holds the enrichment the franchises are found from: a
' library whose TMDB rows were all in the caches, with nothing left to ask
' for, or whose remote step has answered every request. Same as the web
' tuner's franchisesResolved and the Apple TV's foundFranchisesResolved.
function NxFranchiseNumbersAction(awaitFreeze as Boolean, hasFranchises as Boolean, itemCount as Integer, enriched as Boolean, changed as Boolean) as String
    if awaitFreeze then
        if hasFranchises and itemCount > 0 then
            if enriched then return "freeze"
            return "wait"
        end if
        return "none"
    end if
    if changed then return "save"
    return "none"
end function

' The first build with the numbers saved: the freeze is done.
sub NxFranchiseFreezeDone()
    reg = NxRegSection("guide")
    reg.Delete("franchiseAwait")
    reg.Flush()
end sub

' Once per install, before a library load builds anything
' (migrateFranchiseDefaultsIfNeeded). 1.0.36 turned STAR TREK, FAST & FURIOUS
' and JASON BOURNE off by default. An install that has built a lineup before
' (`existing`) records the three as switched on unless the viewer switched them
' off, and awaits the number freeze, so the found franchise channels it has
' keep the old gate. It also records which ids this wrote (`frozen`): a long
' classic stays on as before, but a stock classic the library cannot fill for
' 12 hours leaves the guide unless the viewer switches it on themselves.
sub NxMigrateFranchiseDefaults(existing as Boolean)
    NxMigrateFranchiseDefaultsIn(NxRegSection("guide"), existing)
end sub

sub NxMigrateFranchiseDefaultsIn(reg as Object, existing as Boolean)
    if reg.Read("franchiseMigrated") = "1" then return
    reg.Write("franchiseMigrated", "1")
    if existing then
        choices = NxFranchiseChoicesIn(reg)
        before = choices.enabled
        choices.enabled = NxFranchiseFreezeFormerDefaults(before, choices.disabled)
        for each id in choices.enabled
            if not before.DoesExist(id) then choices.frozen[id] = true
        end for
        lists = NxFranchiseChoiceLists(choices)
        reg.Write("franchisesOn", FormatJson(lists.enabled))
        reg.Write("franchisesOff", FormatJson(lists.disabled))
        reg.Write("franchisesFrozen", FormatJson(lists.frozen))
        reg.Write("franchiseAwait", "1")
    end if
    reg.Flush()
end sub

' The franchises that started switched on before 1.0.36 (upstream's
' FORMER_DEFAULT_ON_IDS). JASON BOURNE was a stock classic, on unless switched
' off, until channels.json retires CH 306.
function NxFranchiseFormerDefaultOnIDs() as Object
    return ["dict:STAR TREK", "dict:FAST & FURIOUS", "dict:JASON BOURNE"]
end function

' Today's effective switches written down once, when the defaults went off:
' a former default the viewer did not switch off is recorded as on. enabledIDs
' and disabledIDs are sets (case-sensitive AAs) or invalid; returns a new set
' (upstream's freezeFormerDefaults).
function NxFranchiseFreezeFormerDefaults(enabledIDs as Dynamic, disabledIDs as Dynamic) as Object
    out = {}
    out.SetModeCaseSensitive()
    if enabledIDs <> invalid then
        for each k in enabledIDs
            out[k] = true
        end for
    end if
    for each id in NxFranchiseFormerDefaultOnIDs()
        off = false
        if disabledIDs <> invalid then off = disabledIDs.DoesExist(id)
        if not off then out[id] = true
    end for
    return out
end function

' `key=number` strings, sorted (FranchiseNumbering.encode).
function NxFranchiseEncodeNumberMap(map as Dynamic) as Object
    out = []
    if type(map) = "roAssociativeArray" then
        for each k in map
            out.Push(k + "=" + NxToStr(map[k]))
        end for
    end if
    out.Sort()
    return out
end function

' FranchiseNumbering.decode: split at the last `=`, unreadable ones dropped.
function NxFranchiseDecodeNumberMap(strings as Dynamic) as Object
    out = {}
    out.SetModeCaseSensitive()
    for each s in NxList(strings)
        if NxIsString(s) then
            at = 0
            for i = Len(s) to 1 step -1
                if Mid(s, i, 1) = "=" then
                    at = i
                    exit for
                end if
            end for
            if at > 1 then
                tail = Mid(s, at + 1)
                digits = tail
                if Left(digits, 1) = "-" then digits = Mid(digits, 2)
                ok = Len(digits) > 0
                for i = 1 to Len(digits)
                    c = Mid(digits, i, 1)
                    if c < "0" or c > "9" then ok = false
                end for
                if ok then out[Left(s, at - 1)] = tail.ToInt()
            end if
        end if
    end for
    return out
end function
