' FILM ROTATION (I-158): a film-only channel offers one slice of its films a day, and the sequel mark that
' keeps the parts of a story in one slice. A port of the rules written above `rotationHash` in
' scripts/nostalgex-daily-manifest.js (and the Apple TV's FilmRotation.swift); scripts/film-rotation-golden.json
' is the Apple TV's answer to every number here, so nothing in this file may differ from it by a bit.
'
' Three things in BrightScript are not what the engine's JavaScript does, and are done by hand here:
'  - a title is read as UTF-8 bytes (roByteArray) and decoded to code points. The device counts a string in
'    code points and the interpreter in UTF-16 units, so Len, Mid and Asc are not used on a title;
'  - LCase may lower-case only ASCII, so NxLowerCodePoint has the table (Latin, Greek, Cyrillic and the
'    like; see its comment for what is not in it);
'  - the sequel mark is parsed from the end of the title, not by a regular expression: roRegex on the
'    device is PCRE, the JavaScript one is not, and "\s", "." and "$" differ.
'
' Copyright (c) 2024 Chad Mueller / Muell Haus Inc. (Nostalgex), MIT License.
' Port copyright (c) 2026 nostalgex-roku contributors, MIT License.

' ── Text as code points and UTF-16 units ────────────────────────────────────

' The code points of `text`, from its UTF-8 bytes. A byte that is not part of a well-formed sequence stands for itself.
function NxCodePoints(text as String) as Object
    out = []
    if text = "" then return out
    ba = CreateObject("roByteArray")
    ba.FromAsciiString(text)
    n = ba.Count()
    i = 0
    while i < n
        b = ba[i]
        cp = b
        used = 1
        if b >= 240 and b < 248 and i + 3 < n then
            cp = ((b and 7) * 262144) + ((ba[i + 1] and 63) * 4096) + ((ba[i + 2] and 63) * 64) + (ba[i + 3] and 63)
            used = 4
        else if b >= 224 and b < 240 and i + 2 < n then
            cp = ((b and 15) * 4096) + ((ba[i + 1] and 63) * 64) + (ba[i + 2] and 63)
            used = 3
        else if b >= 192 and b < 224 and i + 1 < n then
            cp = ((b and 31) * 64) + (ba[i + 1] and 63)
            used = 2
        end if
        out.Push(cp)
        i = i + used
    end while
    return out
end function

' UTF-16 code units of a list of code points: a code point above U+FFFF counts as two.
function NxUnitsOf(cps as Object) as Object
    out = []
    for each cp in cps
        if cp > 65535 then
            v = cp - 65536
            out.Push(55296 + (v \ 1024))
            out.Push(56320 + (v mod 1024))
        else
            out.Push(cp)
        end if
    end for
    return out
end function

function NxTextUnits(text as String) as Object
    return NxUnitsOf(NxCodePoints(text))
end function

' ── The hash ────────────────────────────────────────────────────────────────

' h = 7; for each UTF-16 unit c: h = (h * 257 + c) mod 2147483647.
function NxRotationHashUnits(units as Object) as LongInteger
    h = 7&
    for each c in units
        h = (h * 257& + c) mod 2147483647&
    end for
    return h
end function

function NxRotationHash(text as String) as LongInteger
    return NxRotationHashUnits(NxTextUnits(text))
end function

' splitmix64(hash) >> 33, unsigned: a 31-bit number.
function NxRotationScrambleUnits(units as Object) as LongInteger
    return NxScrambleOfHash(NxRotationHashUnits(units))
end function

' splitmix64(h) >> 33, unsigned, as NxShr(NxSplitmix64(h), 2^33) with the calls written out: it is made once per film and channel.
' (A logical shift right by n of a negative x is ((x and 2^63-1) \ 2^n) + 2^(63-n).)
function NxScrambleOfHash(h as LongInteger) as LongInteger
    z = h + &h9E3779B97F4A7C15&
    if z >= 0 then s = z \ 1073741824& else s = ((z and &h7FFFFFFFFFFFFFFF&) \ 1073741824&) + 8589934592&
    z = ((z or s) and not (z and s)) * &hBF58476D1CE4E5B9&
    if z >= 0 then s = z \ 134217728& else s = ((z and &h7FFFFFFFFFFFFFFF&) \ 134217728&) + 68719476736&
    z = ((z or s) and not (z and s)) * &h94D049BB133111EB&
    if z >= 0 then s = z \ 2147483648& else s = ((z and &h7FFFFFFFFFFFFFFF&) \ 2147483648&) + 4294967296&
    z = (z or s) and not (z and s)
    if z >= 0 then return z \ 8589934592&
    return ((z and &h7FFFFFFFFFFFFFFF&) \ 8589934592&) + 1073741824&
end function

function NxRotationScramble(text as String) as LongInteger
    return NxRotationScrambleUnits(NxTextUnits(text))
end function

' ── JavaScript's character classes ──────────────────────────────────────────

' \s, and String.prototype.trim's set: the same 25 code points (not U+0085, not U+180E).
function NxJsSpace(c as Integer) as Boolean
    if c = 32 then return true
    if c >= 9 and c <= 13 then return true
    if c < 160 then return false
    if c = 160 or c = 5760 or c = 8232 or c = 8233 or c = 8239 or c = 8287 or c = 12288 or c = 65279 then return true
    if c >= 8192 and c <= 8202 then return true
    return false
end function

function NxIsDigit(c as Integer) as Boolean
    return c >= 48 and c <= 57
end function

' ASCII letter folded to lower case (the "i" flag without "u" folds nothing else into the ASCII keywords).
function NxAsciiLower(c as Integer) as Integer
    if c >= 65 and c <= 90 then return c + 32
    return c
end function

' ── Lower case ──────────────────────────────────────────────────────────────

' A code point's lower case, the single-code-point part of Unicode's lower-casing (the two-code-point case, U+0130, and the final
' sigma are in NxLowerCodePoints). Covers ASCII, Latin-1, Latin Extended-A and Additional, Greek, Cyrillic, Armenian, the
' fullwidth Latin, and the letterlike signs (Kelvin, Angstrom, Ohm). NOT covered: Latin Extended-B, C and D (rare letters), Georgian,
' Cherokee, Glagolitic, Coptic, Deseret and the other small cased scripts; those come back unchanged.
function NxLowerCodePoint(c as Integer) as Integer
    if c < 128 then
        if c >= 65 and c <= 90 then return c + 32
        return c
    end if
    if c < 192 then return c
    if c <= 222 then
        if c = 215 then return c
        return c + 32
    end if
    if c < 256 then return c
    if c < 384 then
        if c = 304 then return 105
        if c <= 311 then
            if (c mod 2) = 0 then return c + 1
            return c
        end if
        if c = 312 then return c
        if c >= 313 and c <= 328 then
            if (c mod 2) = 1 then return c + 1
            return c
        end if
        if c = 329 then return c
        if c >= 330 and c <= 375 then
            if (c mod 2) = 0 then return c + 1
            return c
        end if
        if c = 376 then return 255
        if c >= 377 and c <= 382 then
            if (c mod 2) = 1 then return c + 1
            return c
        end if
        return c
    end if
    if c = 416 or c = 431 then return c + 1
    if c >= 536 and c <= 539 then
        if (c mod 2) = 0 then return c + 1
        return c
    end if
    if c >= 880 and c < 1024 then
        if c = 902 then return 940
        if c >= 904 and c <= 906 then return c + 37
        if c = 908 then return 972
        if c = 910 or c = 911 then return c + 63
        if c >= 913 and c <= 929 then return c + 32
        if c >= 931 and c <= 939 then return c + 32
        return c
    end if
    if c >= 1024 and c < 1328 then
        if c <= 1039 then return c + 80
        if c <= 1071 then return c + 32
        if c >= 1120 and c <= 1153 then
            if (c mod 2) = 0 then return c + 1
            return c
        end if
        if c >= 1162 and c <= 1215 then
            if (c mod 2) = 0 then return c + 1
            return c
        end if
        if c = 1216 then return 1231
        if c >= 1217 and c <= 1230 then
            if (c mod 2) = 1 then return c + 1
            return c
        end if
        if c >= 1232 and c <= 1327 then
            if (c mod 2) = 0 then return c + 1
            return c
        end if
        return c
    end if
    if c >= 1329 and c <= 1366 then return c + 48
    if c >= 7680 and c <= 7935 then
        if c = 7838 then return 223
        if c >= 7830 and c <= 7839 then return c
        if (c mod 2) = 0 then return c + 1
        return c
    end if
    if c = 8486 then return 969
    if c = 8490 then return 107
    if c = 8491 then return 229
    if c >= 8544 and c <= 8559 then return c + 16
    if c >= 9398 and c <= 9423 then return c + 26
    if c >= 65313 and c <= 65338 then return c + 32
    return c
end function

' A letter that has a case (what the final sigma looks at, with the ASCII, Latin, Greek and Cyrillic ones that NxLowerCodePoint knows).
function NxIsCased(c as Integer) as Boolean
    if c < 128 then return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
    if c >= 192 and c <= 591 then return c <> 215 and c <> 247
    if c >= 880 and c <= 1327 then return c <> 884 and c <> 885 and c <> 894 and c <> 900 and c <> 901 and c <> 903
    if c >= 1329 and c <= 1366 then return true
    if c >= 7680 and c <= 7935 then return true
    if c >= 65313 and c <= 65338 then return true
    if c >= 65345 and c <= 65370 then return true
    return false
end function

' String.prototype.toLowerCase of a run of code points, locale-free: U+0130 gives "i" and a combining dot above, and a capital
' sigma that ends a word (a cased letter before it, none after) gives the final sigma.
function NxLowerCodePoints(cps as Object) as Object
    out = []
    n = cps.Count()
    for i = 0 to n - 1
        c = cps[i]
        if c = 304 then
            out.Push(105)
            out.Push(775)
        else if c = 931 then
            before = i > 0 and NxIsCased(cps[i - 1])
            after = i + 1 < n and NxIsCased(cps[i + 1])
            if before and not after then out.Push(962) else out.Push(963)
        else
            out.Push(NxLowerCodePoint(c))
        end if
    end for
    return out
end function

' ── The sequel mark ─────────────────────────────────────────────────────────

' Does c[start..] hold the ASCII `word` (lower case), with any case of its letters?
function NxHasWordAt(c as Object, start as Integer, word as String) as Boolean
    n = Len(word)
    if start < 0 or start + n > c.Count() then return false
    for k = 0 to n - 1
        if NxAsciiLower(c[start + k]) <> Asc(Mid(word, k + 1, 1)) then return false
    end for
    return true
end function

' The story and part of a multi-part film, or invalid: the test /^(.*?)[\s:,-]+(?:part|pt\.?)\s*([0-9]{1,2})\s*$/i the engine
' makes (sequelMark), read from the end of the title. `title` is its code points. Returns { base (the lower-cased, trimmed story
' as a key), units (the story's UTF-16 units), ordinal }.
function NxParseSequelMark(c as Object) as Dynamic
    e = c.Count()
    while e > 0 and NxJsSpace(c[e - 1])
        e = e - 1
    end while
    if e = 0 then return invalid
    if not NxIsDigit(c[e - 1]) then return invalid
    ds = e - 1
    if e >= 2 and NxIsDigit(c[e - 2]) then ds = e - 2
    ordinal = 0
    for k = ds to e - 1
        ordinal = ordinal * 10 + (c[k] - 48)
    end for
    p = ds
    while p > 0 and NxJsSpace(c[p - 1])
        p = p - 1
    end while
    ' The word: "part", "pt" or "pt." ending at p.
    ks = -1
    if NxHasWordAt(c, p - 4, "part") then
        ks = p - 4
    else if p >= 1 and c[p - 1] = 46 and NxHasWordAt(c, p - 3, "pt") then
        ks = p - 3
    else if NxHasWordAt(c, p - 2, "pt") then
        ks = p - 2
    end if
    if ks < 0 then return invalid
    ' One or more of [\s:,-] before it; the story is what is in front of the longest such run.
    s = ks
    while s > 0 and (NxJsSpace(c[s - 1]) or c[s - 1] = 58 or c[s - 1] = 44 or c[s - 1] = 45)
        s = s - 1
    end while
    if s = ks then return invalid
    ' "." does not cross LF, CR, U+2028 or U+2029.
    for k = 0 to s - 1
        x = c[k]
        if x = 10 or x = 13 or x = 8232 or x = 8233 then return invalid
    end for
    lowered = NxLowerCodePoints(c.Slice(0, s))
    a = 0
    b = lowered.Count()
    while a < b and NxJsSpace(lowered[a])
        a = a + 1
    end while
    while b > a and NxJsSpace(lowered[b - 1])
        b = b - 1
    end while
    if a = b then return invalid
    story = lowered.Slice(a, b)
    units = NxUnitsOf(story)
    return { base: NxUnitsKey(units), units: units, ordinal: ordinal }
end function

' A string that is the same for the same units: the text itself when it is all ASCII, else a character past ASCII and the numbers.
function NxUnitsKey(units as Object) as String
    plain = true
    for each u in units
        if u > 127 then
            plain = false
            exit for
        end if
    end for
    s = ""
    if plain then
        for each u in units
            s = s + Chr(u)
        end for
        return s
    end if
    ' Starts with a character past ASCII, which no all-ASCII story's key can hold: the two forms never meet.
    s = Chr(255)
    for each u in units
        s = s + u.ToStr() + ","
    end for
    return s
end function

' False when the last character of `title` is a visible ASCII character that is not a digit: the one look that settles most titles.
' A digit, a space or control character from the JavaScript list, or anything past ASCII (NBSP and the other spaces are there) is a maybe.
function NxMayEndInOrdinal(title as String) as Boolean
    last = Right(title, 1)
    if last = "" then return false
    a = Asc(last)
    if a >= 128 then return true
    if a >= 48 and a <= 57 then return true
    if a = 32 or (a >= 9 and a <= 13) then return true
    return false
end function

' The story and part of a movie's title, or invalid. Kept per title for the run: a pool holds each title once or twice a day.
function NxSequelMark(item as Object) as Dynamic
    if item.type <> "movie" then return invalid
    title = item.title
    if title = invalid then return invalid
    ' A mark ends in one or two digits (and perhaps spaces): a title whose last character is neither is no mark, whatever the rest says.
    if not NxMayEndInOrdinal(title) then return invalid
    g = GetGlobalAA()
    fresh = g.nxMarkMemo = invalid
    if not fresh then fresh = g.nxMarkMemoCount > 30000
    if fresh then
        g.nxMarkMemo = {}
        g.nxMarkMemo.SetModeCaseSensitive()
        g.nxMarkMemoCount = 0
    end if
    memo = g.nxMarkMemo
    if memo.DoesExist(title) then
        got = memo[title]
        if type(got) <> "roAssociativeArray" then return invalid
        return got
    end if
    mark = invalid
    ' Every mark has "pt" or "part" in it: most titles stop here.
    low = LCase(title)
    if Instr(1, low, "pt") > 0 or Instr(1, low, "part") > 0 then mark = NxParseSequelMark(NxCodePoints(title))
    g.nxMarkMemoCount = g.nxMarkMemoCount + 1
    if mark = invalid then memo[title] = false else memo[title] = mark
    return mark
end function

' ── The day number the slices count from ────────────────────────────────────

' Days since 1970-01-01 of a calendar date, the Gregorian one (daysFromCivil).
function NxDaysFromCivil(year as Integer, month as Integer, day as Integer) as Integer
    y = year
    if month <= 2 then y = y - 1
    era = y \ 400
    yoe = y - era * 400
    mp = (month + 9) mod 12
    doy = (153 * mp + 2) \ 5 + day - 1
    doe = yoe * 365 + yoe \ 4 - yoe \ 100 + doy
    return era * 146097 + doe - 719468
end function

' The day number of the local calendar date of `dayStartSec` (the day's local midnight): every date is its own number, also where the
' clocks change (NxLocalDay's dayNumber is the UTC floor of local midnight, which is not).
function NxRotationDayNumber(dayStartSec as LongInteger) as Integer
    dt = NxLocalClock(dayStartSec)
    return NxDaysFromCivil(dt.GetYear(), dt.GetMonth(), dt.GetDayOfMonth())
end function

' ── The slices ──────────────────────────────────────────────────────────────

' 2 or more items, and every item that has a duration is a movie (a music video is one).
function NxIsFilmOnlyPool(pool as Object) as Boolean
    if pool.Count() < 2 then return false
    for each item in pool
        if NxDuration(item) > 0 and item.type <> "movie" then return false
    end for
    return true
end function

' { slices: ratingKey -> slice, L } for a film-only pool of more than a day, or invalid. `holder`, when given, is the pool's memo:
' the answer is kept there per channel, for as long as the pool lasts.
function NxRotationSlices(pool as Object, channelId as Integer, holder = invalid as Dynamic) as Dynamic
    if pool.Count() < 2 then return invalid
    cacheKey = channelId.ToStr()
    if holder <> invalid then
        if holder.rotation <> invalid then
            if holder.rotation.DoesExist(cacheKey) then
                got = holder.rotation[cacheKey]
                if type(got) <> "roAssociativeArray" then return invalid
                return got
            end if
        end if
    end if

    result = invalid
    if NxIsFilmOnlyPool(pool) then result = NxBuildRotationSlices(pool, channelId)
    if holder <> invalid then
        if holder.rotation = invalid then holder.rotation = {}
        if result = invalid then holder.rotation[cacheKey] = false else holder.rotation[cacheKey] = result
    end if
    return result
end function

' { fold, pow } of a key's UTF-16 units: the hash fold from 0, and 257^n mod p. Kept for the run, per key.
function NxKeyFold(key as String) as Object
    g = GetGlobalAA()
    fresh = g.nxKeyFolds = invalid
    if not fresh then fresh = g.nxKeyFoldCount > 60000
    if fresh then
        g.nxKeyFolds = {}
        g.nxKeyFolds.SetModeCaseSensitive()
        g.nxKeyFoldCount = 0
    end if
    got = g.nxKeyFolds[key]
    if got <> invalid then return got
    fold = 0&
    pow = 1&
    for each c in NxTextUnits(key)
        fold = (fold * 257& + c) mod 2147483647&
        pow = (pow * 257&) mod 2147483647&
    end for
    got = { fold: fold, pow: pow }
    g.nxKeyFolds[key] = got
    g.nxKeyFoldCount = g.nxKeyFoldCount + 1
    return got
end function

function NxBuildRotationSlices(pool as Object, channelId as Integer) as Dynamic
    ' A pool of under two days is one slice: nothing to cut.
    total = 0&
    for each item in pool
        total = total + NxDuration(item) * 60&
    end for
    l% = total \ 86400&
    if total <= 0 or l% <= 1 then return invalid

    chText = channelId.ToStr()
    prefixStory = NxTextUnits(chText + "|#")
    ' The fold of a hash is linear: hash(prefix + key) = (hash(prefix) * 257^n + fold(key)) mod p, with fold(key) the same fold
    ' from 0 and n the key's units. fold(key) does not depend on the channel, so it is made once per key, not once per channel,
    ' and the prefix "<channel>|" is hashed once for the pool.
    hashItemPrefix = NxRotationHashUnits(NxTextUnits(chText + "|"))
    n = pool.Count()
    ' A film with no mark is a group of its own, "<channel>|<key>": two films that two servers number alike are one group (they
    ' share a slice, as on every platform), each still its own entry in the slices. A story is one group, "<channel>|#<story>". Both
    ' are kept at the pool index of the first part. No object is made for a lone film: its sort key is all there is.
    storyAt = []
    sortKeys = []
    stories = invalid
    firstOfKey = {}
    firstOfKey.SetModeCaseSensitive()
    twins = invalid
    for index = 0 to n - 1
        item = pool[index]
        storyAt.Push(invalid)
        mark = NxSequelMark(item)
        if mark = invalid then
            first = firstOfKey[item.ratingKey]
            if first = invalid then
                firstOfKey[item.ratingKey] = index
                kf = NxKeyFold(item.ratingKey)
                hash = (hashItemPrefix * kf.pow + kf.fold) mod 2147483647&
                sortKeys.Push(NxScrambleOfHash(hash) * 4194304& + index)
            else
                ' The same key again (another server's film): into the first one's group.
                if twins = invalid then twins = {}
                tk = first.ToStr()
                if twins[tk] = invalid then twins[tk] = []
                twins[tk].Push(item)
            end if
        else
            if stories = invalid then
                stories = {}
                stories.SetModeCaseSensitive()
            end if
            text = chText + "|#" + mark.base
            g = stories[text]
            if g = invalid then
                units = []
                units.Append(prefixStory)
                units.Append(mark.units)
                g = { members: [], first: index, seconds: 0&, key: NxScrambleOfHash(NxRotationHashUnits(units)) }
                stories[text] = g
                storyAt[index] = g
                ' Sorted by (scramble, first index): one number, scramble * 2^22 + first, as no pool has 4 million items.
                sortKeys.Push(g.key * 4194304& + index)
            end if
            g.members.Push(NxSliceKey(item))
            g.seconds = g.seconds + NxDuration(item) * 60&
        end if
    end for
    sortKeys = NxSortLongs(sortKeys)

    slices = {}
    slices.SetModeCaseSensitive()
    cum = 0&
    for each k in sortKeys
        at% = k and 4194303&
        slice% = (cum * l%) \ total
        g = storyAt[at%]
        if g = invalid then
            item = pool[at%]
            slices[NxSliceKey(item)] = slice%
            cum = cum + NxDuration(item) * 60&
            if twins <> invalid then
                more = twins[at%.ToStr()]
                if more <> invalid then
                    for each other in more
                        slices[NxSliceKey(other)] = slice%
                        cum = cum + NxDuration(other) * 60&
                    end for
                end if
            end if
        else
            for each id in g.members
                slices[id] = slice%
            end for
            cum = cum + g.seconds
        end if
    end for
    return { slices: slices, l: l% }
end function

' Ascending. The device's own sort, checked in one pass, and a merge sort where it did not order 64-bit numbers.
function NxSortLongs(a as Object) as Object
    n = a.Count()
    if n < 2 then return a
    own = []
    own.Append(a)
    own.Sort()
    ok = own.Count() = n
    if ok then
        for i = 1 to n - 1
            if own[i - 1] > own[i] then
                ok = false
                exit for
            end if
        end for
    end if
    if ok then return own
    return NxMergeSortLongs(a)
end function

function NxMergeSortLongs(a as Object) as Object
    n = a.Count()
    if n < 2 then return a
    mid = n \ 2
    left = NxMergeSortLongs(a.Slice(0, mid))
    right = NxMergeSortLongs(a.Slice(mid, n))
    out = []
    i = 0
    j = 0
    nl = left.Count()
    nr = right.Count()
    while i < nl and j < nr
        if left[i] <= right[j] then
            out.Push(left[i])
            i = i + 1
        else
            out.Push(right[j])
            j = j + 1
        end if
    end while
    while i < nl
        out.Push(left[i])
        i = i + 1
    end while
    while j < nr
        out.Push(right[j])
        j = j + 1
    end while
    return out
end function

' What the slices are looked up by: the item's key, with its server where it has one, so two films that two servers number the
' same stay two entries. (The hash text of a film is the plain key, "<channel>|<key>": the same on every server.)
function NxSliceKey(item as Object) as String
    if item.serverIndex = invalid then return NxToStr(item.ratingKey)
    return item.serverIndex.ToStr() + "|" + NxToStr(item.ratingKey)
end function

' How many days from `day` an item's slice comes up: 0 today, 1 tomorrow.
function NxRotationItemDue(r as Object, item as Object) as Integer
    slice = r.slices[NxSliceKey(item)]
    if slice = invalid then slice = 0
    return (((slice - r.day) mod r.l) + r.l) mod r.l
end function

' What the rotation says for today: { slices, l, day } where it applies and is on, else invalid. Used for the look-ahead cap.
function NxRotationDue(pool as Object, channelId as Integer, rotationDay as Integer, holder = invalid as Dynamic) as Dynamic
    if not NxFilmRotationOn() then return invalid
    r = NxRotationSlices(pool, channelId, holder)
    if r = invalid then return invalid
    return { slices: r.slices, l: r.l, day: rotationDay }
end function

' `ordered` with today's slice first, then tomorrow's, and so on; unchanged where the rotation does not apply.
function NxRotateFilms(ordered as Object, pool as Object, channelId as Integer, rotationDay as Integer, holder = invalid as Dynamic) as Object
    if not NxFilmRotationOn() or ordered.Count() < 2 then return ordered
    r = NxRotationSlices(pool, channelId, holder)
    if r = invalid then return ordered
    due = { slices: r.slices, l: r.l, day: rotationDay }
    stacks = []
    for k = 1 to r.l
        stacks.Push([])
    end for
    for each item in ordered
        stacks[NxRotationItemDue(due, item)].Push(item)
    end for
    out = []
    for each stack in stacks
        out.Append(stack)
    end for
    return out
end function
