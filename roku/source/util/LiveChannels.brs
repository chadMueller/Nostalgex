' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' The live channels.json (Trello N-074). The app ships a channels.json; this
' keeps a newer copy of it from https://www.nostalgex.app/channels.json, so a
' channel change doesn't wait for a release. The same file the web tuner and
' the Apple TV read.
'
' How it fits:
'   - LiveChannelsTask fetches at launch (once the guide is up) and about every
'     24 h on a TV left on, off the render thread, with a short timeout. It
'     only stores: NxLiveChannelsStore accepts a copy or throws it away.
'   - A guide build reads the config through NxChannelsConfig: the newest
'     accepted copy, else the bundled one. A copy that arrives mid-session is
'     therefore applied at the next guide build (a rebuild, a package change,
'     the 6-hour refresh), never to a guide that is playing.
'
' What is accepted. channels.json has no format field; its `version` is a
' content counter that only goes up (50 today). A copy is taken when it
'   - parses to an object with non-empty channels, bundles and exclusiveRules;
'   - has an integer version, not below this build's own (an older live file
'     would take channels away) ;
'   - names a `formatVersion` this build understands, if it names one at all (1 today:
'     a file that ever changes shape must say so, and an old build then keeps
'     what it has);
'   - lists every channel as an object with an id and a name, no id twice;
'   - is under 2 MB.
' Anything else is rejected and the cache is left as it was.
'
' franchises.json rides the same way (1.0.16, the Apple TV's FranchiseConfigStore): its own
' copy at https://www.nostalgex.app/franchises.json, fetched by the same task right after
' channels.json, kept under the same rules (NxLiveFranchisesAccept) and read by a guide build
' through NxFranchisesConfig, the kept copy or the bundled one.

function NxLiveChannelsUrl() as String
    return "https://www.nostalgex.app/channels.json"
end function

' The newest file format this build reads. A file without `formatVersion` is 1.
function NxLiveChannelsFormat() as Integer
    return 1
end function

function NxLiveChannelsMaxBytes() as Integer
    return 2000000
end function

' How often the app asks for a newer channels.json, at launch, when a link wakes it and on the
' 15-minute check: at most this often, after a try that worked and after one that did not. The
' one place to change it. The request is conditional (If-None-Match), so an unchanged file costs
' a 304 with no body.
function NxLiveChannelsIntervalSec() as Integer
    return 3600
end function

function NxLiveChannelsEverySec() as Integer
    return NxLiveChannelsIntervalSec()
end function

function NxLiveChannelsRetrySec() as Integer
    return NxLiveChannelsIntervalSec()
end function

function NxLiveChannelsPath(root as String) as String
    return root + "/nostalgex-channels.json"
end function

' { ok, reason, doc, version }: the text checked as the rules above say.
' bundledVersion is the version of the channels.json in the package.
function NxLiveChannelsAccept(text as Dynamic, bundledVersion as Integer) as Object
    if type(text) <> "String" and type(text) <> "roString" then return NxLiveReject("no text")
    if Len(text) = 0 then return NxLiveReject("empty")
    if Len(text) > NxLiveChannelsMaxBytes() then return NxLiveReject("too big")
    doc = ParseJson(text)
    if type(doc) <> "roAssociativeArray" then return NxLiveReject("not a JSON object")
    v = doc.version
    if type(v) <> "roInt" and type(v) <> "Integer" and type(v) <> "roInteger" and type(v) <> "LongInteger" then return NxLiveReject("no version")
    if v < 1 then return NxLiveReject("bad version")
    if v < bundledVersion then return NxLiveReject("older than this build's")
    fmt = doc.formatVersion
    if fmt <> invalid then
        if (type(fmt) <> "roInt" and type(fmt) <> "Integer" and type(fmt) <> "roInteger") or fmt < 1 then return NxLiveReject("bad formatVersion")
        if fmt > NxLiveChannelsFormat() then return NxLiveReject("formatVersion " + fmt.ToStr() + " is newer than this build reads")
    end if
    if type(doc.bundles) <> "roArray" or doc.bundles.Count() = 0 then return NxLiveReject("no bundles")
    if type(doc.exclusiveRules) <> "roArray" then return NxLiveReject("no exclusive rules")
    if type(doc.channels) <> "roArray" or doc.channels.Count() = 0 then return NxLiveReject("no channels")
    seen = {}
    for each ch in doc.channels
        if type(ch) <> "roAssociativeArray" then return NxLiveReject("a channel is not an object")
        if ch.id = invalid or ch.name = invalid then return NxLiveReject("a channel has no id or name")
        key = ch.id.ToStr()
        if seen[key] = true then return NxLiveReject("channel id " + key + " twice")
        seen[key] = true
    end for
    return { ok: true, reason: "", doc: doc, version: v }
end function

function NxLiveReject(reason as String) as Object
    return { ok: false, reason: reason, doc: invalid, version: 0 }
end function

' The `version` of a channels.json's text without parsing it: the key is the
' first in the file. -1 when it isn't found.
function NxLiveVersionOf(text as String) as Integer
    head = Left(text, 120)
    at = Instr(1, head, """version""")
    if at = 0 then return -1
    rest = Mid(head, at + 9)
    n = 0
    digits = 0
    for i = 1 to Len(rest)
        c = Asc(Mid(rest, i, 1))
        if c >= 48 and c <= 57 then
            n = n * 10 + (c - 48)
            digits = digits + 1
        else if digits > 0 then
            exit for
        else if c <> 32 and c <> 58 and c <> 10 and c <> 13 and c <> 9 then
            return -1
        end if
    end for
    if digits = 0 then return -1
    return n
end function

' A fetched body: accepted, it replaces the cache and is stamped on `store`
' (a registry section: Read, Write, Flush); rejected, nothing is touched but
' the time of the try. Returns the accept result, with `stored` true when the
' cache was written.
function NxLiveChannelsStore(body as Dynamic, root as String, store as Object, nowSec as LongInteger, bundledVersion as Integer) as Object
    res = NxLiveChannelsAccept(body, bundledVersion)
    return NxLiveKeep(res, body, NxLiveChannelsPath(root), store, nowSec)
end function

' What a fetched body does to the kept copy at `path`, given the verdict `res` ({ ok, reason,
' doc, version }): accepted, it replaces the copy and is stamped on `store`; rejected, nothing
' is touched but the time of the try. Returns `res` with `stored` set.
function NxLiveKeep(res as Object, body as Dynamic, path as String, store as Object, nowSec as LongInteger) as Object
    res.stored = false
    if store <> invalid then store.Write("tried", nowSec.ToStr())
    if res.ok then
        tmp = path + ".new"
        DeleteFile(tmp)
        if NxLiveWriteFile(tmp, body) then
            ' A file that reads back as what was fetched replaces the cache; the rename is the commit.
            if NxLiveVersionOf(NxLiveReadFile(tmp)) = res.version then
                DeleteFile(path)
                if MoveFile(tmp, path) then res.stored = true
            end if
        end if
        DeleteFile(tmp)
        if not res.stored then
            res.ok = false
            res.reason = "could not save"
        end if
    end if
    if store <> invalid then
        if res.stored then
            store.Write("okAt", nowSec.ToStr())
            store.Write("version", res.version.ToStr())
        end if
        store.Flush()
    end if
    return res
end function

' Whether the app should fetch again: NxLiveChannelsIntervalSec after the last try, at once with
' none.
function NxLiveChannelsDue(store as Object, nowSec as LongInteger) as Boolean
    if store = invalid then return true
    tried = Val(store.Read("tried"))
    if tried <= 0 then return true
    ok = Val(store.Read("okAt"))
    gap = NxLiveChannelsRetrySec()
    if ok >= tried then gap = NxLiveChannelsEverySec()
    return nowSec - tried >= gap
end function

' The channels config a guide build reads: { config, source } where source is
' "cache" or "bundled". The cached copy is checked again here (an app update
' can leave a cache older than its own file, and a file can be damaged), and
' anything wrong with it means the bundled copy. bundledPath is pkg:/data/channels.json.
function NxChannelsConfig(root as String, bundledPath as String) as Object
    ' The package's own file always exists: ReadAsciiFile, as the loader always read it.
    bundledText = ReadAsciiFile(bundledPath)
    bundledVersion = NxLiveVersionOf(bundledText)
    path = NxLiveChannelsPath(root)
    if bundledVersion >= 0 then
        cached = NxLiveReadFile(path)
        cv = NxLiveVersionOf(cached)
        ' Equal to the bundled version is the same content: not worth parsing again.
        if cv > bundledVersion then
            parse = CreateObject("roTimespan")
            res = NxLiveChannelsAccept(cached, bundledVersion)
            print "channels: the saved live copy read and checked in "; parse.TotalMilliseconds(); " ms ("; Len(cached) \ 1024; " KB)"
            if res.ok then return { config: NxApplyAddOns(res.doc), source: "cache", version: res.version }
            print "channels: the saved live copy is not usable ("; res.reason; "); using the bundled one"
        end if
    end if
    return { config: NxApplyAddOns(ParseJson(bundledText)), source: "bundled", version: bundledVersion }
end function

' ── Add-ons ─────────────────────────────────────────────────────────────────

' The rule keys this build implements, which an add-on may require (docs/COUNTRY-RULE.md section 6). Each
' engine keeps its own list: a key is added here in the same change that makes the filter read it.
function NxSupportedAddOnKeys() as Object
    return ["countries"]
end function

' Channels that need a rule key older builds drop go in the file's top-level `addOns`, so those builds never
' see them: they ignore a key they do not know (checked on the released 1.0.16 and 1.0.17 trees by
' tests/tools/AddOnsReleasedProof.brs, result in docs/DEVLOG.md), and formatVersion stays 1. Each add-on is { id, requires: [rule keys], bundles, channels, exclusiveRules }.
' An add-on is merged only when this build implements every key in `requires`, its channels after the file's
' channels, its bundles after the file's bundles, its exclusiveRules after the file's; otherwise it is left
' out whole. One that is malformed is left out whole too, as is one whose channel id is already taken
' (the publish check holds ids and numbers unique across the file, add-ons included; this is the backstop).
' Returns `doc` with the merged add-ons in its lists; a file without add-ons comes back unchanged.
function NxApplyAddOns(doc as Dynamic) as Dynamic
    if type(doc) <> "roAssociativeArray" then return doc
    list = doc.addOns
    if type(list) <> "roArray" then return doc
    supported = NxSupportedAddOnKeys()
    for each addOn in list
        why = NxAddOnProblem(doc, addOn, supported)
        label = "?"
        if type(addOn) = "roAssociativeArray" then
            if NxIsString(addOn.id) then label = addOn.id
        end if
        if why <> "" then
            print "channels: add-on "; label; " left out: "; why
        else
            doc.channels.Append(NxList(addOn.channels))
            doc.bundles.Append(NxList(addOn.bundles))
            if type(addOn.exclusiveRules) = "roArray" then doc.exclusiveRules.Append(addOn.exclusiveRules)
            print "channels: add-on "; label; " merged ("; NxList(addOn.channels).Count(); " channels)"
        end if
    end for
    return doc
end function

' Why an add-on is not merged into `doc`, or "" when it can be.
function NxAddOnProblem(doc as Object, addOn as Dynamic, supported as Object) as String
    if type(addOn) <> "roAssociativeArray" then return "not an object"
    if type(addOn.requires) <> "roArray" then return "no requires list"
    ' An empty list would take an add-on that asks for nothing, so no build could keep it out: skipped.
    if addOn.requires.Count() = 0 then return "an empty requires list"
    for each key in addOn.requires
        if not NxIsString(key) then return "a required key is not a string"
        if not NxHasValue(supported, key) then return "needs the rule key " + key + ", which this build does not read"
    end for
    if addOn.channels <> invalid and type(addOn.channels) <> "roArray" then return "channels is not a list"
    if addOn.bundles <> invalid and type(addOn.bundles) <> "roArray" then return "bundles is not a list"
    if addOn.exclusiveRules <> invalid and type(addOn.exclusiveRules) <> "roArray" then return "exclusiveRules is not a list"
    if type(doc.channels) <> "roArray" or type(doc.bundles) <> "roArray" or type(doc.exclusiveRules) <> "roArray" then return "the file has no lists to merge into"
    taken = {}
    for each ch in doc.channels
        if type(ch) = "roAssociativeArray" then
            if ch.id <> invalid then taken[ch.id.ToStr()] = true
        end if
    end for
    for each ch in NxList(addOn.channels)
        if type(ch) <> "roAssociativeArray" then return "a channel is not an object"
        if ch.id = invalid or ch.name = invalid then return "a channel has no id or name"
        key = ch.id.ToStr()
        if taken.DoesExist(key) then return "channel id " + key + " is already taken"
        taken[key] = true
    end for
    haveBundle = {}
    for each b in doc.bundles
        if type(b) = "roAssociativeArray" then
            if b.id <> invalid then haveBundle[b.id.ToStr()] = true
        end if
    end for
    for each b in NxList(addOn.bundles)
        if type(b) <> "roAssociativeArray" then return "a bundle is not an object"
        if b.id = invalid then return "a bundle has no id"
        if haveBundle.DoesExist(b.id.ToStr()) then return "bundle id " + b.id.ToStr() + " is already taken"
        haveBundle[b.id.ToStr()] = true
    end for
    return ""
end function

' A file's text, "" when it isn't there. Through bytes, as the saved library is
' (source/plex/LibrarySnapshot.brs): roFileSystem is invalid on the render
' thread, where Settings reads the config, and ReadAsciiFile refuses big files.
function NxLiveReadFile(path as String) as String
    bytes = CreateObject("roByteArray")
    if not bytes.ReadFile(path) then return ""
    return bytes.ToAsciiString()
end function

function NxLiveWriteFile(path as String, text as String) as Boolean
    bytes = CreateObject("roByteArray")
    bytes.FromAsciiString(text)
    return bytes.WriteFile(path)
end function

' ── franchises.json ─────────────────────────────────────────────────────────

function NxLiveFranchisesUrl() as String
    return "https://www.nostalgex.app/franchises.json"
end function

' The newest franchises.json format this build reads. A file without `formatVersion` is 1.
function NxLiveFranchisesFormat() as Integer
    return 1
end function

function NxLiveFranchisesPath(root as String) as String
    return root + "/nostalgex-franchises.json"
end function

' { ok, reason, doc, version }: whether a downloaded franchises.json may be built from. As the Apple
' TV's FranchiseConfigStore.verdict: an object with an integer version, a formatVersion this build
' reads (a missing one is 1), at least one franchise (each an object with a name) and a version not
' older than the copy in this build. Under 2 MB, as channels.json.
function NxLiveFranchisesAccept(text as Dynamic, bundledVersion as Integer) as Object
    if type(text) <> "String" and type(text) <> "roString" then return NxLiveReject("no text")
    if Len(text) = 0 then return NxLiveReject("empty")
    if Len(text) > NxLiveChannelsMaxBytes() then return NxLiveReject("too big")
    doc = ParseJson(text)
    if type(doc) <> "roAssociativeArray" then return NxLiveReject("not a JSON object")
    v = doc.version
    if type(v) <> "roInt" and type(v) <> "Integer" and type(v) <> "roInteger" and type(v) <> "LongInteger" then return NxLiveReject("no version")
    if v < 1 then return NxLiveReject("bad version")
    fmt = doc.formatVersion
    if fmt <> invalid then
        if (type(fmt) <> "roInt" and type(fmt) <> "Integer" and type(fmt) <> "roInteger") or fmt < 1 then return NxLiveReject("bad formatVersion")
        if fmt > NxLiveFranchisesFormat() then return NxLiveReject("formatVersion " + fmt.ToStr() + " is newer than this build reads")
    end if
    if type(doc.franchises) <> "roArray" or doc.franchises.Count() = 0 then return NxLiveReject("no franchises")
    for each f in doc.franchises
        if type(f) <> "roAssociativeArray" then return NxLiveReject("a franchise is not an object")
        if type(f.canonicalName) <> "String" and type(f.canonicalName) <> "roString" then return NxLiveReject("a franchise has no name")
    end for
    if v < bundledVersion then return NxLiveReject("older than this build's")
    return { ok: true, reason: "", doc: doc, version: v }
end function

function NxLiveFranchisesStore(body as Dynamic, root as String, store as Object, nowSec as LongInteger, bundledVersion as Integer) as Object
    res = NxLiveFranchisesAccept(body, bundledVersion)
    return NxLiveKeep(res, body, NxLiveFranchisesPath(root), store, nowSec)
end function

' The franchise dictionary a guide build reads: { config, source, version }, the kept copy when it
' still passes, else the bundled one (pkg:/data/franchises.json). Checked again here as NxChannelsConfig
' checks channels.json.
function NxFranchisesConfig(root as String, bundledPath as String) as Object
    bundledText = ReadAsciiFile(bundledPath)
    bundledVersion = NxLiveVersionOf(bundledText)
    if bundledVersion >= 0 then
        cached = NxLiveReadFile(NxLiveFranchisesPath(root))
        cv = NxLiveVersionOf(cached)
        if cv > bundledVersion then
            res = NxLiveFranchisesAccept(cached, bundledVersion)
            if res.ok then return { config: res.doc, source: "cache", version: res.version }
            print "franchises: the saved live copy is not usable ("; res.reason; "); using the bundled one"
        end if
    end if
    return { config: ParseJson(bundledText), source: "bundled", version: bundledVersion }
end function

' What the cache keys carry of the live franchises.json in use, as NxLiveChannelsKeyPart does.
function NxLiveFranchisesKeyPart(store as Dynamic) as String
    if store = invalid then return ""
    v = store.Read("version")
    if v = "" then return ""
    return "+f" + v
end function

' What the cache keys carry of the live copy in use: its version when one is cached, so a new copy
' makes the saved guide and pools another build's (they are rebuilt from the saved library), "" with
' none. The registry stamp (version) is what a guide build reads the cache by.
function NxLiveChannelsKeyPart(store as Dynamic) as String
    if store = invalid then return ""
    v = store.Read("version")
    if v = "" then return ""
    return "+c" + v
end function

' Whether a copy just stored is newer than the one a build uses: past the bundled copy and past the
' version cached before it. A copy equal to what is in use changes nothing and rebuilds nothing.
function NxLiveChannelsIsNew(version as Integer, previous as Integer, bundledVersion as Integer) as Boolean
    use = previous
    if bundledVersion > use then use = bundledVersion
    return version > use
end function

' A library over this many titles is not rebuilt behind a running guide for a new channels.json: a rebuild
' holds the saved library and the new pools at once, and the guide's memory is held for the same reason
' (I-091: a rebuild is cut about 3,200 titles sooner than first setup). The next launch applies the new copy.
function NxLiveRebuildMaxTitles() as Integer
    return 3000
end function

' Whether the channels are rebuilt now, behind the guide, from `titles` saved titles, the app's memory at `pct` of
' `limitKB` (pct -1: no reading, judged by the size alone). Both must hold: the size cap above, and the 1.0.14 margin
' rule (NxScanProjectedFull, the rule a scan is judged by: the reading, the build's cost for these titles and, on a
' device under the Stick Plus's limit, the sweep's reserve must stay under the stop line, 80% on a small device, 90% on
' a normal one). A rebuild from the saved library has no scan, so the build's cost never reaches the load's own check
' (nxScanBiggest stays 0): this is where the apply asks it. Not met: the apply waits for the next launch.
function NxLiveRebuildNow(titles as Integer, pct = -1 as Integer, limitKB = 0 as Integer) as Boolean
    if titles > NxLiveRebuildMaxTitles() then return false
    if pct >= 0 and NxScanProjectedFull(pct, titles, limitKB) then return false
    return true
end function
