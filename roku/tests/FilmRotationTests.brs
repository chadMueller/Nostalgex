' FILM ROTATION (I-158): scripts/film-rotation-golden.json (copied unchanged to tests/vectors/), which the Apple TV's
' FilmRotation.swift answers bit for bit: the hash and scramble of a text, the story and part a title's sequel mark gives
' (the Unicode corners of the regular expression), and for four pools the slices and each day's order after the rotation.
' The same numbers come out of source/schedule/FilmRotation.brs on the TV and in the interpreter. Returns the failure count.

function NxRunFilmRotationTests(goldenPath as String) as Integer
    golden = ParseJson(ReadAsciiFile(goldenPath))
    if golden = invalid then
        print "FAIL cannot read "; goldenPath
        return 1
    end if
    r = { pass: 0, fail: 0 }

    for each h in golden.hash
        NxCheck(r, "hash of " + h[0], NxRotationHash(h[0]).ToStr(), NxToStr(h[1]))
        NxCheck(r, "scramble of " + h[0], NxRotationScramble(h[0]).ToStr(), NxToStr(h[2]))
    end for

    for each s in golden.stories
        mark = NxSequelMark({ type: "movie", title: s[0] })
        label = "story of " + s[0]
        if s[1] = invalid then
            NxCheck(r, label, "none", "none")
            if mark <> invalid then NxCheck(r, label, "a mark", "none")
        else if mark = invalid then
            NxCheck(r, label, "none", "a mark")
        else
            NxCheck(r, label, mark.base, NxUnitsKey(NxTextUnits(s[1])))
            NxCheck(r, label + " part", mark.ordinal.ToStr(), NxToStr(s[2]))
        end if
        ' Only a movie has a mark.
        if NxSequelMark({ type: "episode", title: s[0] }) <> invalid then NxCheck(r, "an episode has no mark: " + s[0], "a mark", "none")
    end for

    for pi = 0 to golden.pools.Count() - 1
        pl = golden.pools[pi]
        pool = []
        for each it in pl.items
            pool.Push({ ratingKey: it[0], duration: it[1], title: it[2], type: "movie" })
        end for
        memo = {}
        ri = NxRotationSlices(pool, pl.channelId, memo)
        gotL = 1
        if ri <> invalid then gotL = ri.l
        NxCheck(r, pl.name + " slices", gotL.ToStr(), NxToStr(pl.L))
        for each it in pool
            want = invalid
            if pl.slices <> invalid then want = pl.slices[it.ratingKey]
            got = "none"
            if ri <> invalid then
                if ri.slices[it.ratingKey] <> invalid then got = ri.slices[it.ratingKey].ToStr()
            end if
            if want = invalid then want = "none" else want = want.ToStr()
            NxCheck(r, pl.name + " slice of " + it.ratingKey, got, want)
        end for
        ' From the cache the second time, and from a pool with no memo: the same.
        NxCheck(r, pl.name + " cached", NxSlicesText(NxRotationSlices(pool, pl.channelId, memo)), NxSlicesText(ri))
        NxCheck(r, pl.name + " uncached", NxSlicesText(NxRotationSlices(pool, pl.channelId)), NxSlicesText(ri))
        for each day in pl.orders
            got = []
            for each it in NxRotateFilms(pool, pool, pl.channelId, day.ToInt(), memo)
                got.Push(it.ratingKey)
            end for
            want = []
            for each id in pl.orders[day]
                want.Push(id)
            end for
            NxCheck(r, pl.name + " day " + day, FormatJson(got), FormatJson(want))
        end for
        ' With the rotation off the day's order stays as it was.
        NxSetFilmRotation(false)
        off = NxRotateFilms(pool, pool, pl.channelId, 20450, memo)
        NxSetFilmRotation(true)
        NxCheck(r, pl.name + " off", (off.Count() = pool.Count() and off[0].ratingKey = pool[0].ratingKey).ToStr(), "true")
    end for

    ' Two servers that number two films alike: two entries in the slices (looked up by server and key), one group, so one slice
    ' ("<channel>|<key>" is what is hashed and grouped, with no server in it).
    two = []
    for srv = 0 to 1
        for k = 1 to 20
            two.Push({ ratingKey: k.ToStr(), duration: 150, title: "Film " + srv.ToStr() + "-" + k.ToStr(), type: "movie", serverIndex: srv })
        end for
    end for
    rt = NxRotationSlices(two, 7)
    NxCheck(r, "two servers keep 40 entries", rt.slices.Count().ToStr(), "40")
    NxCheck(r, "two servers cut into 4 slices", rt.l.ToStr(), "4")
    same = 0
    for k = 1 to 20
        if rt.slices["0|" + k.ToStr()] = rt.slices["1|" + k.ToStr()] then same = same + 1
    end for
    NxCheck(r, "a film and its twin on the other server share a slice", same.ToStr(), "20")
    dueToday = 0
    for each it in two
        if NxRotationItemDue({ slices: rt.slices, l: rt.l, day: 0 }, it) = 0 then dueToday = dueToday + 1
    end for
    NxCheck(r, "a quarter of them are due today", dueToday.ToStr(), "10")
    ' The same pool with one server's films alone: a film's group has the same scramble, so the slices of the shared keys line up.
    solo = []
    for k = 1 to 20
        solo.Push({ ratingKey: k.ToStr(), duration: 150, title: "Film 0-" + k.ToStr(), type: "movie", serverIndex: 0 })
    end for
    rs = NxRotationSlices(solo, 7)
    NxCheck(r, "one server's pool cuts into 2 slices", rs.l.ToStr(), "2")

    ' The lower-case table's later additions.
    NxCheck(r, "lower case S and T with comma below", NxLowerCodePoint(536).ToStr() + " " + NxLowerCodePoint(538).ToStr(), "537 539")
    NxCheck(r, "lower case O and U with horn", NxLowerCodePoint(416).ToStr() + " " + NxLowerCodePoint(431).ToStr(), "417 432")
    NxCheck(r, "lower case Cyrillic supplement", NxLowerCodePoint(1280).ToStr() + " " + NxLowerCodePoint(1326).ToStr(), "1281 1327")
    ' The two forms of a story key never meet: an all-ASCII story and the same digits as text.
    ' A story whose text is literally "u:233," made the old form's key for the one letter U+00E9 ("u:233,"); the two stay apart.
    NxCheck(r, "an ASCII story key and a non-ASCII one differ", (NxUnitsKey(NxTextUnits("u:233,")) <> NxUnitsKey([233])).ToStr(), "true")
    NxCheck(r, "an ASCII story's key is its text", NxUnitsKey(NxTextUnits("u:233,")), "u:233,")

    ' The calendar date, whatever the zone: 1970-01-01 is 0, 2026-12-29 is 20816, a leap day counts.
    NxCheck(r, "day number 1970-01-01", NxDaysFromCivil(1970, 1, 1).ToStr(), "0")
    NxCheck(r, "day number 2000-02-29", NxDaysFromCivil(2000, 2, 29).ToStr(), "11016")
    NxCheck(r, "day number 2000-03-01", NxDaysFromCivil(2000, 3, 1).ToStr(), "11017")
    NxCheck(r, "day number 2026-12-29", NxDaysFromCivil(2026, 12, 29).ToStr(), "20816")
    NxCheck(r, "day number 1969-12-31", NxDaysFromCivil(1969, 12, 31).ToStr(), "-1")

    print "film rotation golden (Apple TV): "; r.pass; " passed,"; r.fail; " failed"
    return r.fail
end function

function NxSlicesText(ri as Dynamic) as String
    if ri = invalid then return "none"
    keys = []
    for each k in ri.slices
        keys.Push(k)
    end for
    keys.Sort()
    out = ri.l.ToStr()
    for each k in keys
        out = out + "|" + k + "=" + ri.slices[k].ToStr()
    end for
    return out
end function
