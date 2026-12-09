' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Runs source/util/LiveChannels.brs, the live channels.json (N-074): which copy
' is accepted, that a rejected one leaves the cache as it was, the order the
' guide build chooses (cache, then bundled), and that a copy stored mid-session
' is not in a config already in hand. Hand-written cases on a stand-in registry
' (NxFakeRegistry, tests/LaunchGuardTests.brs) and a folder in tmp:. Returns the
' failure count.

function NxRunLiveChannelsTests(channelsPath as String) as Integer
    r = { pass: 0, fail: 0 }
    dir = "tmp:/nx-live-channels-test"
    NxLiveTestClean(dir)
    CreateDirectory(dir)

    ' ── Accept ──
    NxCheck(r, "the bundled file is accepted", FormatJson(NxLiveChannelsAccept(ReadAsciiFile(channelsPath), 0).ok), "true")
    bundled = NxLiveVersionOf(ReadAsciiFile(channelsPath))
    NxCheck(r, "the bundled file's version is read without parsing", FormatJson(bundled > 0), "true")
    NxCheck(r, "the same version as the build's is accepted", FormatJson(NxLiveChannelsAccept(NxLiveDoc(7, "", 2), 7).ok), "true")
    NxCheck(r, "a newer version is accepted", FormatJson(NxLiveChannelsAccept(NxLiveDoc(8, "", 2), 7).ok), "true")
    NxCheck(r, "an older version is rejected", NxLiveChannelsAccept(NxLiveDoc(6, "", 2), 7).reason, "older than this build's")
    NxCheck(r, "format 1 is accepted", FormatJson(NxLiveChannelsAccept(NxLiveDoc(8, """formatVersion"":1,", 2), 7).ok), "true")
    NxCheck(r, "a newer format is rejected", NxLiveChannelsAccept(NxLiveDoc(8, """formatVersion"":2,", 2), 7).reason, "formatVersion 2 is newer than this build reads")
    NxCheck(r, "a format that isn't a number is rejected", NxLiveChannelsAccept(NxLiveDoc(8, """formatVersion"":""x"",", 2), 7).reason, "bad formatVersion")
    NxCheck(r, "not JSON is rejected", NxLiveChannelsAccept("<html>502 Bad Gateway</html>", 7).reason, "not a JSON object")
    NxCheck(r, "a JSON array is rejected", NxLiveChannelsAccept("[1,2]", 7).reason, "not a JSON object")
    NxCheck(r, "empty text is rejected", NxLiveChannelsAccept("", 7).reason, "empty")
    NxCheck(r, "no text is rejected", NxLiveChannelsAccept(invalid, 7).reason, "no text")
    NxCheck(r, "an empty channels list is rejected", NxLiveChannelsAccept(NxLiveDoc(8, "", 0), 7).reason, "no channels")
    NxCheck(r, "no channels key is rejected", NxLiveChannelsAccept("{""version"":8,""bundles"":[{""id"":1}],""exclusiveRules"":[]}", 7).reason, "no channels")
    NxCheck(r, "no version is rejected", NxLiveChannelsAccept("{""bundles"":[{""id"":1}],""exclusiveRules"":[],""channels"":[{""id"":1,""name"":""A""}]}", 7).reason, "no version")
    NxCheck(r, "no bundles is rejected", NxLiveChannelsAccept("{""version"":8,""bundles"":[],""exclusiveRules"":[],""channels"":[{""id"":1,""name"":""A""}]}", 7).reason, "no bundles")
    NxCheck(r, "a channel with no name is rejected", NxLiveChannelsAccept("{""version"":8,""bundles"":[{""id"":1}],""exclusiveRules"":[],""channels"":[{""id"":1}]}", 7).reason, "a channel has no id or name")
    NxCheck(r, "an id twice is rejected", NxLiveChannelsAccept("{""version"":8,""bundles"":[{""id"":1}],""exclusiveRules"":[],""channels"":[{""id"":1,""name"":""A""},{""id"":1,""name"":""B""}]}", 7).reason, "channel id 1 twice")
    big = NxLiveDoc(8, "", 2) + String(NxLiveChannelsMaxBytes(), " ")
    NxCheck(r, "over 2 MB is rejected", NxLiveChannelsAccept(big, 7).reason, "too big")

    ' ── The version without a parse ──
    NxCheck(r, "version first in the file", NxLiveVersionOf("{" + Chr(10) + "  ""version"": 50," + Chr(10) + "  ""x"": 1}").ToStr(), "50")
    NxCheck(r, "no version in the head", NxLiveVersionOf("{""x"":1}").ToStr(), "-1")
    NxCheck(r, "version not a number", NxLiveVersionOf("{""version"":""a""}").ToStr(), "-1")

    ' ── Store: a good copy becomes the cache ──
    reg = NxFakeRegistry()
    now& = 1800000000
    res = NxLiveChannelsStore(NxLiveDoc(8, "", 2), dir, reg, now&, 7)
    NxCheck(r, "a good copy is stored", FormatJson(res.stored), "true")
    NxCheck(r, "the cache is that copy", NxLiveVersionOf(NxLiveReadFile(NxLiveChannelsPath(dir))).ToStr(), "8")
    NxCheck(r, "the stamp: version", reg.Read("version"), "8")
    NxCheck(r, "the stamp: when it worked", reg.Read("okAt"), now&.ToStr())
    NxCheck(r, "the stamp: when it was tried", reg.Read("tried"), now&.ToStr())
    NxCheck(r, "no temp file left", FormatJson(NxLiveTestHas(dir, "nostalgex-channels.json.new")), "false")

    ' ── Store: a bad copy is rejected and the cache is kept ──
    later& = now& + 90000
    for each bad in ["<html>", "{""version"":9,""bundles"":[{""id"":1}],""exclusiveRules"":[],""channels"":[]}", NxLiveDoc(9, """formatVersion"":5,", 2), NxLiveDoc(3, "", 2)]
        res = NxLiveChannelsStore(bad, dir, reg, later&, 7)
        NxCheck(r, "rejected: " + Left(bad, 24), FormatJson(res.stored), "false")
        NxCheck(r, "cache kept after: " + Left(bad, 24), NxLiveVersionOf(NxLiveReadFile(NxLiveChannelsPath(dir))).ToStr(), "8")
    end for
    NxCheck(r, "the stamp's version is kept", reg.Read("version"), "8")
    NxCheck(r, "the last good time is kept", reg.Read("okAt"), now&.ToStr())
    NxCheck(r, "the try is noted", reg.Read("tried"), later&.ToStr())

    ' ── Due ──
    fresh = NxFakeRegistry()
    NxCheck(r, "never tried: due", FormatJson(NxLiveChannelsDue(fresh, now&)), "true")
    good = NxFakeRegistry()
    good.Write("tried", now&.ToStr()) : good.Write("okAt", now&.ToStr())
    NxCheck(r, "the interval is one named constant, an hour", NxLiveChannelsIntervalSec().ToStr(), "3600")
    NxCheck(r, "after a good fetch, 59 min: not due", FormatJson(NxLiveChannelsDue(good, now& + 59 * 60)), "false")
    NxCheck(r, "after a good fetch, 1 h: due", FormatJson(NxLiveChannelsDue(good, now& + 3600)), "true")
    failed = NxFakeRegistry()
    failed.Write("tried", now&.ToStr()) : failed.Write("okAt", (now& - 86400).ToStr())
    NxCheck(r, "after a failed try, 30 min: not due", FormatJson(NxLiveChannelsDue(failed, now& + 1800)), "false")
    NxCheck(r, "after a failed try, 1 h: due", FormatJson(NxLiveChannelsDue(failed, now& + 3600)), "true")

    ' ── A new copy, and what the cache keys carry of it ──
    NxCheck(r, "newer than the bundled copy and nothing cached: new", FormatJson(NxLiveChannelsIsNew(51, 0, 50)), "true")
    NxCheck(r, "the same as the bundled copy: not new", FormatJson(NxLiveChannelsIsNew(50, 0, 50)), "false")
    NxCheck(r, "the same as the cached copy: not new", FormatJson(NxLiveChannelsIsNew(52, 52, 50)), "false")
    NxCheck(r, "newer than the cached copy: new", FormatJson(NxLiveChannelsIsNew(53, 52, 50)), "true")
    NxCheck(r, "a library up to 3,000 titles is rebuilt behind the guide", FormatJson(NxLiveRebuildNow(1546)) + FormatJson(NxLiveRebuildNow(3000)), "truetrue")
    NxCheck(r, "a bigger one waits for the next launch", FormatJson(NxLiveRebuildNow(3001)) + FormatJson(NxLiveRebuildNow(72000)), "falsefalse")
    ' The 1.0.14 margin rule on top of the size (3,000 titles: a 150 MB limit adds 20 points for the build and 8 for the
    ' sweep's reserve against the 80 stop line; a normal device adds 5 against 90).
    NxCheck(r, "150 MB limit, 3,000 titles, memory 51%: rebuilt", FormatJson(NxLiveRebuildNow(3000, 51, 153600)), "true")
    NxCheck(r, "150 MB limit, 3,000 titles, memory 52%: waits for the next launch", FormatJson(NxLiveRebuildNow(3000, 52, 153600)), "false")
    NxCheck(r, "256 MB limit, 3,000 titles, memory 62% rebuilt, 63% waits", FormatJson(NxLiveRebuildNow(3000, 62, 262144)) + FormatJson(NxLiveRebuildNow(3000, 63, 262144)), "truefalse")
    NxCheck(r, "a normal limit, 3,000 titles, memory 84% rebuilt, 85% waits", FormatJson(NxLiveRebuildNow(3000, 84, 501760)) + FormatJson(NxLiveRebuildNow(3000, 85, 501760)), "truefalse")
    NxCheck(r, "no memory reading: the size alone decides", FormatJson(NxLiveRebuildNow(3000, -1, 153600)) + FormatJson(NxLiveRebuildNow(3001, -1, 153600)), "truefalse")
    keyed = NxFakeRegistry()
    NxCheck(r, "no live copy: nothing in the key", NxLiveChannelsKeyPart(keyed) + NxLiveChannelsKeyPart(invalid), "")
    keyed.Write("version", "51")
    NxCheck(r, "a live copy in use: its version is in the key", NxLiveChannelsKeyPart(keyed), "+c51")

    ' ── Choose: the cache, then the bundled copy ──
    bdir = dir + "/b"
    CreateDirectory(bdir)
    root = dir + "/root"
    CreateDirectory(root)
    bpath = bdir + "/channels.json"
    NxLiveWriteFile(bpath, NxLiveDoc(7, "", 2))
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "no cache: the bundled copy", got.source, "bundled")
    NxCheck(r, "no cache: its version", got.config.version.ToStr(), "7")
    inHand = got.config
    NxLiveChannelsStore(NxLiveDoc(9, "", 3), root, NxFakeRegistry(), now&, 7)
    NxCheck(r, "a copy stored mid-session is not in the config in hand", inHand.version.ToStr() + "/" + inHand.channels.Count().ToStr(), "7/2")
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "the next build reads the cache", got.source, "cache")
    NxCheck(r, "the next build: its version", got.config.version.ToStr(), "9")
    NxCheck(r, "the next build: its channels", got.config.channels.Count().ToStr(), "3")
    NxLiveWriteFile(bpath, NxLiveDoc(12, "", 2))
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "an app update past the cache: the bundled copy", got.source + "/" + got.config.version.ToStr(), "bundled/12")
    NxLiveWriteFile(bpath, NxLiveDoc(7, "", 2))
    NxLiveWriteFile(NxLiveChannelsPath(root), "{""version"": 20, ""channels"": [")
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "a damaged cache: the bundled copy", got.source + "/" + got.config.version.ToStr(), "bundled/7")
    NxLiveWriteFile(NxLiveChannelsPath(root), NxLiveDoc(20, """formatVersion"":9,", 2))
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "a cache in a format this build doesn't read: the bundled copy", got.source, "bundled")
    DeleteFile(NxLiveChannelsPath(root))
    got = NxChannelsConfig(root, bpath)
    NxCheck(r, "cache gone: the bundled copy", got.source, "bundled")

    ' ── franchises.json: the same keeping rules, its own file ──
    NxCheck(r, "franchises: the bundled file is accepted", FormatJson(NxLiveFranchisesAccept(ReadAsciiFile("pkg:/data/franchises.json"), 0).ok), "true")
    NxCheck(r, "franchises: its version is read without parsing", FormatJson(NxLiveVersionOf(ReadAsciiFile("pkg:/data/franchises.json")) > 0), "true")
    NxCheck(r, "franchises: the same version as the build's is accepted", FormatJson(NxLiveFranchisesAccept(NxLiveFrDoc(7, "", 2), 7).ok), "true")
    NxCheck(r, "franchises: a newer version is accepted", FormatJson(NxLiveFranchisesAccept(NxLiveFrDoc(8, "", 2), 7).ok), "true")
    NxCheck(r, "franchises: an older version is rejected", NxLiveFranchisesAccept(NxLiveFrDoc(6, "", 2), 7).reason, "older than this build's")
    NxCheck(r, "franchises: format 1 is accepted", FormatJson(NxLiveFranchisesAccept(NxLiveFrDoc(8, """formatVersion"":1,", 2), 7).ok), "true")
    NxCheck(r, "franchises: a newer format is rejected", NxLiveFranchisesAccept(NxLiveFrDoc(8, """formatVersion"":2,", 2), 7).reason, "formatVersion 2 is newer than this build reads")
    NxCheck(r, "franchises: a format that isn't a number is rejected", NxLiveFranchisesAccept(NxLiveFrDoc(8, """formatVersion"":""x"",", 2), 7).reason, "bad formatVersion")
    NxCheck(r, "franchises: not JSON is rejected", NxLiveFranchisesAccept("<html>502</html>", 7).reason, "not a JSON object")
    NxCheck(r, "franchises: empty text is rejected", NxLiveFranchisesAccept("", 7).reason, "empty")
    NxCheck(r, "franchises: no franchises is rejected, so a broken file never empties them", NxLiveFranchisesAccept(NxLiveFrDoc(8, "", 0), 7).reason, "no franchises")
    NxCheck(r, "franchises: no franchises key is rejected", NxLiveFranchisesAccept("{""version"":8}", 7).reason, "no franchises")
    NxCheck(r, "franchises: no version is rejected", NxLiveFranchisesAccept("{""franchises"":[{""canonicalName"":""A""}]}", 7).reason, "no version")
    NxCheck(r, "franchises: a franchise with no name is rejected", NxLiveFranchisesAccept("{""version"":8,""franchises"":[{""note"":""x""}]}", 7).reason, "a franchise has no name")
    frReg = NxFakeRegistry()
    res = NxLiveFranchisesStore(NxLiveFrDoc(8, "", 2), dir, frReg, now&, 7)
    NxCheck(r, "franchises: a good copy is stored", FormatJson(res.stored), "true")
    NxCheck(r, "franchises: the cache is that copy", NxLiveVersionOf(NxLiveReadFile(NxLiveFranchisesPath(dir))).ToStr(), "8")
    NxCheck(r, "franchises: the stamp: version", frReg.Read("version"), "8")
    res = NxLiveFranchisesStore("<html>", dir, frReg, later&, 7)
    NxCheck(r, "franchises: a bad copy is not stored", FormatJson(res.stored), "false")
    NxCheck(r, "franchises: the cache is kept after it", NxLiveVersionOf(NxLiveReadFile(NxLiveFranchisesPath(dir))).ToStr(), "8")
    NxCheck(r, "franchises: the key part carries the live version", NxLiveFranchisesKeyPart(frReg) + "|" + NxLiveFranchisesKeyPart(NxFakeRegistry()) + "|" + NxLiveFranchisesKeyPart(invalid), "+f8||")
    NxCheck(r, "franchises: the url", NxLiveFranchisesUrl(), "https://www.nostalgex.app/franchises.json")
    fdir = dir + "/b"
    froot = dir + "/root"
    fpath = fdir + "/franchises.json"
    NxLiveWriteFile(fpath, NxLiveFrDoc(7, "", 2))
    got = NxFranchisesConfig(froot, fpath)
    NxCheck(r, "franchises: no cache, the bundled copy", got.source + "/" + got.config.version.ToStr(), "bundled/7")
    NxLiveFranchisesStore(NxLiveFrDoc(9, "", 3), froot, NxFakeRegistry(), now&, 7)
    got = NxFranchisesConfig(froot, fpath)
    NxCheck(r, "franchises: the next build reads the cache", got.source + "/" + got.config.version.ToStr() + "/" + got.config.franchises.Count().ToStr(), "cache/9/3")
    NxLiveWriteFile(fpath, NxLiveFrDoc(12, "", 2))
    got = NxFranchisesConfig(froot, fpath)
    NxCheck(r, "franchises: an app update past the cache, the bundled copy", got.source + "/" + got.config.version.ToStr(), "bundled/12")
    NxLiveWriteFile(fpath, NxLiveFrDoc(7, "", 2))
    NxLiveWriteFile(NxLiveFranchisesPath(froot), "{""version"": 20, ""franchises"": [")
    got = NxFranchisesConfig(froot, fpath)
    NxCheck(r, "franchises: a damaged cache, the bundled copy", got.source + "/" + got.config.version.ToStr(), "bundled/7")
    DeleteFile(NxLiveFranchisesPath(froot))
    NxCheck(r, "franchises: cache gone, the bundled copy", NxFranchisesConfig(froot, fpath).source, "bundled")

    NxLiveTestClean(dir)
    print "live channels cases: "; r.pass; " passed,"; r.fail; " failed"
    return r.fail
end function

' A channels.json with `n` channels, a version and extra top-level text.
function NxLiveDoc(version as Integer, extra as String, n as Integer) as String
    chans = []
    for i = 1 to n
        chans.Push("{""id"":" + i.ToStr() + ",""name"":""CH " + i.ToStr() + """}")
    end for
    return "{""version"":" + version.ToStr() + "," + extra + """bundles"":[{""id"":1,""name"":""B""}],""exclusiveRules"":[],""channels"":[" + chans.Join(",") + "]}"
end function

' A franchises.json with `n` franchises, a version and extra top-level text.
function NxLiveFrDoc(version as Integer, extra as String, n as Integer) as String
    list = []
    for i = 1 to n
        list.Push("{""canonicalName"":""FR " + i.ToStr() + """,""tmdbCollectionIDs"":[" + (9000 + i).ToStr() + "]}")
    end for
    return "{""version"":" + version.ToStr() + "," + extra + """franchises"":[" + list.Join(",") + "]}"
end function

function NxLiveTestHas(dir as String, name as String) as Boolean
    for each f in ListDir(dir)
        if f = name then return true
    end for
    return false
end function

sub NxLiveTestClean(dir as String)
    for each part in ["/b", "/root"]
        for each f in ListDir(dir + part)
            DeleteFile(dir + part + "/" + f)
        end for
        DeleteDirectory(dir + part)
    end for
    for each f in ListDir(dir)
        DeleteFile(dir + "/" + f)
    end for
    DeleteDirectory(dir)
end sub
