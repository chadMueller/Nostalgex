package com.muellhaus.nostalgex.engine

import kotlinx.serialization.json.JsonObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.time.LocalDateTime
import java.time.ZonedDateTime

/**
 * A channel in the guide: its definition from channels.json and the pool it airs from.
 * `weather` is CH 299 LOCAL WEATHER (I-016): in no package and with no pool, the app draws it; it plays no programme.
 */
class GuideChannel(val def: ChannelConfig.StockChannel, val pool: List<MediaItem>, val weather: Boolean = false) {
    val id get() = def.id
    val number get() = def.number
    val name get() = def.name
    /** Gated: its pool changes with the hour (timeRestrictions), so it packs after the rest of the lineup. */
    val ref = ScheduleChannel(def.id, def.isPremiereChannel, def.timeRestrictions != null)
}

/**
 * The library turned into channels, and what each airs: plex-tuner.html's
 * repopulateChannelsFromLibrary, applyBundleFilter, autoEnableBundlesWithContent,
 * rebuildAllSchedules and nextAfterEnd, over the engine.
 */
class Lineup(
    private val config: ChannelConfig,
    private val memberships: JsonObject?,
    private val engine: DailyManifest,
    private val serverKey: String,
    /** "plex", "jellyfin" or "emby": Emby leaves Dolby Vision profile 5 off channels (isLeftOffChannels). */
    private val backend: String = "plex",
    /** franchises.json, for the found franchises and the fold. Empty: no franchise is found. */
    private val franchiseDefinitions: List<FranchiseDefinition> = emptyList(),
) {
    /** The viewer's franchise and collection switches (Prefs), by stable id and collection id. */
    data class FranchiseChoices(
        val enabledFranchises: Set<String> = emptySet(),
        val disabledFranchises: Set<String> = emptySet(),
        val enabledCollections: Set<String> = emptySet(),
        /** Ids in [enabledFranchises] that the one-time former-defaults freeze wrote, not the viewer: they never switch a short classic on. */
        val frozenFranchises: Set<String> = emptySet(),
    )

    /** Sign-out or a switch: the cached film slices go with the lineup instead of waiting for the garbage collector. */
    fun release() = engine.clearSlices()

    @Volatile var franchiseChoices = FranchiseChoices()

    /**
     * The remembered static franchise numbers (FranchiseNumbering, key "f:dict:ROCKY" or "c:<collection id>"). Every
     * franchise build numbers from them; the new map goes to [onNumberMap] when it changed.
     */
    @Volatile var numberMap: Map<String, Int> = emptyMap()

    /**
     * True until an install from before 1.0.36 has frozen its numbers: every franchise then keeps the old gate (3+
     * films), so the 12 hour rule never takes away a channel the viewer already has. Cleared by the first franchise
     * build, which freezes today's numbers.
     */
    @Volatile var keepAll = false

    /** Told the franchise number map to remember, when a build changed it or froze it. */
    @Volatile var onNumberMap: ((Map<String, Int>) -> Unit)? = null

    /** The server's collections, read with the library. */
    private var collections: List<ServerCollection> = emptyList()

    /** The FRANCHISES package and the server collections at the last build (FranchiseLineup.build). */
    var franchises: FranchiseLineup.Result? = null
        private set

    /** The classics' pools as their rules built them, before what the franchises add. */
    private val rulePools = HashMap<Int, List<MediaItem>>()

    /** What the weather channel shows in the guide: its row's channel, the place's name and the line the info panel reads. Null: the switch is off. */
    class WeatherRow(val channel: GuideChannel, val place: () -> String, val summary: () -> String, val temperature: () -> String = { "" })

    @Volatile private var weatherRow: WeatherRow? = null
    /** The packages at the last build or switch, so the weather switch can redo the guide on its own. */
    private var lastBundles: Set<String> = emptySet()

    /** The weather channel in or out of the guide (Settings > WEATHER). It joins only a guide that has other channels. */
    fun setWeather(row: WeatherRow?) {
        weatherRow = row
        channels = select(lastBundles)
    }

    /** Runtime channels: found franchises and server collections, CH 311-499. */
    private var runtime: List<GuideChannel> = emptyList()

    /** The pools built at the last library load: the chosen packages' channels, or every channel if those filled nothing. */
    private val pools = ConcurrentHashMap<Int, List<MediaItem>>()
    /** The library and filter options of the last build, so switching a package on filters only its channels. */
    private var items: List<MediaItem> = emptyList()
    private var opts: ChannelFilter.Options? = null

    var channels: List<GuideChannel> = emptyList()
        private set

    /** How long the last build spent working out per-item facts (all its filter passes). */
    val prepareMs: Long get() = prepareNanos.get() / 1_000_000
    private val prepareNanos = java.util.concurrent.atomic.AtomicLong()

    /** How many channels the filter passes since the last build worked through, the classics' pass included (the startup log line). */
    val channelsFiltered: Int get() = filteredCount.get()
    private val filteredCount = AtomicInteger()

    /** Each channel's guide at the last rebuild, after one title on two channels was resolved. */
    var schedules: Map<Int, Schedule> = emptyMap()
        private set

    /** The half hour the last rebuild's guide window starts at (ChannelScheduleBuilder.windowStart), unix seconds. */
    var windowStartSec: Long = 0
        private set

    /**
     * Filters the chosen packages' channels, and every other channel only when those fill
     * nothing, as the web tuner builds every channel only on a first load
     * (staticChannelIDsForPoolBuild). Channels are filtered in parallel. Returns the packages it
     * switched on, if none of the chosen ones had content.
     */
    fun build(
        items: List<MediaItem>,
        enabledBundles: Set<String>,
        collections: List<ServerCollection> = emptyList(),
        onProgress: (Int, Int) -> Unit = { _, _ -> },
    ): Set<String> {
        this.collections = collections
        val opts = ChannelFilter.Options(memberships, config.exclusiveRules, backend)
        prepareNanos.set(0)
        filteredCount.set(0)
        this.items = items
        this.opts = opts
        pools.clear()
        val chosen = bundleChannelIds(enabledBundles)
        filter(items, config.channels.filter { it.id in chosen }, opts, pools, onProgress)

        var bundles = enabledBundles
        if (select(bundles).isEmpty()) {
            filter(items, config.channels.filter { !pools.containsKey(it.id) }, opts, pools, onProgress)
            // NostalgexLibraryLoad.bundlesToAutoEnable: every package with content that isn't seasonal.
            val available = availableIds()
            val extra = config.bundles.filter { b ->
                !b.id.startsWith("collections-") && b.activeMonths == null && b.id !in bundles && b.channelIDs.any { it in available }
            }.map { it.id }
            bundles = bundles + extra
        }
        applyFranchises(bundles)
        lastBundles = bundles
        channels = select(bundles)
        return bundles - enabledBundles
    }

    /**
     * Demo mode: these channels and nothing else, with no library and no filtering
     * (enterDemoMode's `channels = DemoData.channels()`). Schedules, tuning and the next
     * programme work as for any lineup. Packages don't apply: [setBundles] leaves it as it is.
     */
    fun airFixed(fixed: List<GuideChannel>) {
        channels = fixed
    }

    private fun franchiseBundle() = config.bundles.firstOrNull { it.id == FRANCHISES_BUNDLE }

    /**
     * rebuildFoundFranchises, applyFranchiseFolds and materializeDynamicChannels together
     * (FranchiseLineup.build): the found franchises, what each classic gains, which server
     * collections fold away, and the runtime channels. Rerun when a franchise or collection
     * switch changes; the rule-built pools are kept, so nothing is filtered again.
     */
    private fun applyFranchises(bundles: Set<String>) {
        val o = opts ?: return
        val classicIds = franchiseBundle()?.channelIDs ?: emptyList()
        // The classics' rule pools, filtered once even with the package off (Settings counts them).
        val missing = config.channels.filter { it.id in classicIds && !pools.containsKey(it.id) }
        if (missing.isNotEmpty()) filter(items, missing, o, pools) { _, _ -> }
        for (id in classicIds) rulePools.getOrPut(id) { pools[id] ?: emptyList() }
        val defs = config.channels.associateBy { it.id }
        val stock = classicIds.mapNotNull { id ->
            val def = defs[id] ?: return@mapNotNull null
            val pool = rulePools[id] ?: emptyList()
            if (pool.size < def.minItems) null else FranchiseLineup.Stock(id, def.number, def.name, pool)
        }
        val staticChannels = config.channels.mapNotNull { def ->
            val pool = (if (def.id in rulePools) rulePools[def.id] else pools[def.id]) ?: return@mapNotNull null
            if (pool.size < def.minItems) null else Collections.StockChannel(def.id, def.number, def.name, pool)
        }
        val eligible = items.filterNot { ChannelFilter.isLeftOffChannels(it, backend) }
        val c = franchiseChoices
        val result = FranchiseLineup.build(
            franchiseDefinitions, FRANCHISES_BUNDLE in bundles, c.enabledFranchises, c.disabledFranchises,
            eligible, stock, classicIds, memberships, config.exclusiveRules,
            FranchiseLineup.CollectionInput(collections, Collections.indexLibrary(eligible) { it.serverUrl ?: "" }, staticChannels, c.enabledCollections),
            numberMap = numberMap, keepAll = keepAll, frozenIDs = c.frozenFranchises,
        )
        franchises = result
        // The first build after the update freezes today's numbers; later ones remember a new franchise's number.
        if (keepAll || result.numberMap != numberMap) {
            numberMap = result.numberMap
            keepAll = false
            onNumberMap?.invoke(result.numberMap)
        }
        for (id in classicIds) pools[id] = (rulePools[id] ?: emptyList()) + (result.stockAdditions[id] ?: emptyList())
        runtime = result.channels.map { ch ->
            GuideChannel(
                ChannelConfig.StockChannel(ch.id, ch.number, ch.name, ch.colorHex, ch.category.wire, ch.minItems, null, null, false),
                ch.itemPool.filter { it.duration > 0 },
            )
        }
    }

    /**
     * Where the library lands with every package on (LibraryDiagnostics.coverage), for the
     * coverage line under RESCAN LIBRARY. The channels of packages that are off haven't been
     * filtered (the guide doesn't need them), so they are filtered here, once; their pools are
     * kept, so switching such a package on later filters nothing. A channel counts when its pool
     * reaches its minItems; the collection and franchise channels count as built.
     */
    fun coverage(): LibraryDiagnostics.Coverage? {
        val o = opts ?: return null
        val missing = config.channels.filter { !pools.containsKey(it.id) }
        if (missing.isNotEmpty()) filter(items, missing, o, pools) { _, _ -> }
        // Only channels with rules, as the Apple TV counts: one without rules takes the whole library.
        val counted = config.channels.filter { it.rules != null }.mapNotNull { def -> pools[def.id]?.takeIf { it.size >= def.minItems } } +
            runtime.map { it.pool }
        return LibraryDiagnostics.coverage(items, counted)
    }

    /** A franchise or collection switch: the franchise step again, then the guide. */
    fun setFranchiseChoices(choices: FranchiseChoices, enabledBundles: Set<String>) {
        franchiseChoices = choices
        applyFranchises(enabledBundles)
        lastBundles = enabledBundles
        channels = select(enabledBundles)
    }

    /**
     * The lineup for a new set of packages, as rebuildLineupAfterBundleChange: a package switched
     * on filters only the channels not built yet; one switched off just leaves the guide.
     */
    fun setBundles(enabledBundles: Set<String>) {
        val o = opts ?: return
        val missing = bundleChannelIds(enabledBundles).filter { !pools.containsKey(it) }.toSet()
        filter(items, config.channels.filter { it.id in missing }, o, pools) { _, _ -> }
        applyFranchises(enabledBundles)
        lastBundles = enabledBundles
        channels = select(enabledBundles)
    }

    /** Settings' line for a package: each channel's name and whether the library fills it (bundleChannelAvailability). */
    fun availability(bundle: ChannelConfig.Bundle): List<Pair<String, Boolean>> {
        val available = availableIds()
        val defs = config.channels.associateBy { it.id }
        return bundle.channelIDs.mapNotNull { id -> defs[id]?.let { it.name to (id in available) } }
    }

    /** A channel the library doesn't fill: its definition, and how many titles match its rules now. */
    data class OffAir(val def: ChannelConfig.StockChannel, val matched: Int)

    /**
     * WHY AREN'T THESE ON AIR? (I-004): a package's channels that didn't fill, rule-based ones
     * only (a channel with no rules has nothing to explain). The count is the pool the last
     * build filtered, the same pass that decided the channel, so it can't drift from it.
     */
    fun offAir(bundle: ChannelConfig.Bundle): List<OffAir> {
        val available = availableIds()
        val defs = config.channels.associateBy { it.id }
        return bundle.channelIDs.filter { it !in available }.mapNotNull { id ->
            defs[id]?.takeIf { it.rules != null }?.let { OffAir(it, pools[id]?.size ?: 0) }
        }
    }

    /**
     * The package sidebar's rows (bundleJumpTargets): each package on, at the earliest of its
     * channels in the guide, in guide order, so a seasonal package leading the guide leads here.
     */
    fun jumpTargets(enabledBundles: Set<String>): List<Pair<ChannelConfig.Bundle, GuideChannel>> {
        val position = HashMap<Int, Int>()
        channels.forEachIndexed { i, ch -> position.putIfAbsent(ch.id, i) }
        // FRANCHISES is one entry for the classics, found franchises and franchise collections;
        // the other collections get OTHER COLLECTIONS (bundleJumpTargets).
        val franchiseIds = runtime.filter { it.def.category == CollectionCategory.FRANCHISES.wire }.map { it.id }
        val otherIds = runtime.filter { it.def.category != CollectionCategory.FRANCHISES.wire }.map { it.id }
        val bundles = config.bundles.map { b -> if (b.id == FRANCHISES_BUNDLE) b.copy(channelIDs = b.channelIDs + franchiseIds) else b } +
            listOfNotNull(if (otherIds.isEmpty()) null else ChannelConfig.Bundle(OTHER_COLLECTIONS_BUNDLE, "MY COLLECTIONS", otherIds, null))
        return bundles.filter { it.id in enabledBundles || it.id == OTHER_COLLECTIONS_BUNDLE }
            .mapNotNull { b -> b.channelIDs.mapNotNull { position[it] }.minOrNull()?.let { at -> Triple(b, channels[at], at) } }
            .sortedBy { it.third }
            .map { it.first to it.second }
    }

    /**
     * Channel id to the bundle the guide's stripe names it by (GuideStripes.membership). FRANCHISES is one
     * bundle: the stock classics, the franchises found in the library and the server's franchise collections,
     * as in [jumpTargets]; the other collections are in no bundle, so they get a plain stripe.
     */
    fun stripeMembership(enabledBundles: Set<String>): Map<Int, GuideStripes.GuideBundle> =
        GuideStripes.membership(
            config.bundles, enabledBundles,
            runtime.filter { it.def.category == CollectionCategory.FRANCHISES.wire }.map { it.id },
            FRANCHISES_BUNDLE, FRANCHISE_COLLECTIONS_BUNDLE,
        )

    /**
     * Every def's pool over [items], filtered a slice at a time: a slice's item facts are worked out, every def runs
     * over the slice, and the facts are let go before the next slice (I-153: facts for a whole big library were
     * about 1.5 KB an item and held for the session, an OutOfMemoryError on a TV with a 50,000-item library). The facts
     * are an array this call owns, so nothing shared is written and filter passes on other threads (a package
     * switch and the coverage line can overlap) never see each other's. A pool is per item, so the slices joined in
     * order are the pool the whole library gives. [prepareMs] adds up the facts time.
     */
    private fun filter(
        items: List<MediaItem>,
        defs: List<ChannelConfig.StockChannel>,
        opts: ChannelFilter.Options,
        into: MutableMap<Int, List<MediaItem>>,
        onProgress: (Int, Int) -> Unit,
    ) {
        if (defs.isEmpty()) return
        val done = AtomicInteger()
        val slices = maxOf(1, (items.size + FILTER_SLICE - 1) / FILTER_SLICE)
        val acc = defs.associate { it.id to ArrayList<MediaItem>() }
        val channels = defs.associate { it.id to ChannelFilter.Channel(it.id, it.rules, it.category) }
        var from = 0
        do {
            val slice = items.subList(from, minOf(items.size, from + FILTER_SLICE))
            val t0 = System.nanoTime()
            val facts = opts.factsOf(slice)
            prepareNanos.addAndGet(System.nanoTime() - t0)
            defs.parallelStream().forEach { def ->
                val taken = ChannelFilter.filterPool(slice, channels.getValue(def.id), opts, facts)
                acc.getValue(def.id).addAll(taken) // one list per def, and a def runs on one thread at a time
                onProgress(done.incrementAndGet(), defs.size * slices)
            }
            from += FILTER_SLICE
        } while (from < items.size)
        for (def in defs) into[def.id] = acc.getValue(def.id)
        filteredCount.addAndGet(defs.size)
    }

    private fun bundleChannelIds(bundles: Set<String>) = config.bundles.filter { it.id in bundles }.flatMap { it.channelIDs }.toSet()

    private fun availableIds() = config.channels.filter { (pools[it.id]?.size ?: 0) >= it.minItems }.map { it.id }.toSet()

    private fun select(bundles: Set<String>, now: LocalDateTime = LocalDateTime.now()): List<GuideChannel> {
        val ids = bundleChannelIds(bundles)
        val available = availableIds()
        // GuideChannelOrder: the channels of every seasonal package on and in season lead, in
        // package order; the rest by number (seasonalLeadIDs, sortChannelsForGuide).
        val lead = config.bundles.filter { Season.isSeasonal(it) && it.id in bundles && Season.isInSeason(it, now) }
            .flatMap { it.channelIDs }.distinct()
        val rank = lead.withIndex().associate { (i, id) -> id to i }
        // A classic switched off in the franchise list leaves the guide on its own (applyBundleFilter).
        val packageOn = FRANCHISES_BUNDLE in bundles
        val classicIds = franchiseBundle()?.channelIDs ?: emptyList()
        val switchedOff = franchises?.switchedOffStock ?: emptySet()
        // So does one this library cannot fill for 12 hours (1.0.36).
        val shortStock = franchises?.shortStock ?: emptySet()
        val picked = config.channels.filter { it.id in ids && it.id in available }
            .filter { FranchiseLineup.stockVisible(it.id, packageOn, classicIds, switchedOff, shortStock) }
            .map { GuideChannel(it, pools.getValue(it.id).filter { item -> item.duration > 0 }) }
        // Found franchises and franchise collections go with the package; other collections air when switched on.
        val dynamic = runtime.filter { it.def.category != CollectionCategory.FRANCHISES.wire || packageOn }
        // LOCAL WEATHER, CH 299, is a guest of whatever else is on: it never makes a guide of its own.
        val weather = if (picked.isNotEmpty() || dynamic.isNotEmpty()) listOfNotNull(weatherRow?.channel) else emptyList()
        val rest = (picked.filter { it.id !in rank } + dynamic + weather).sortedBy { it.number }
        return picked.filter { it.id in rank }.sortedBy { rank.getValue(it.id) } + rest
    }

    /** Watershed (Settings > SCHEDULE): read at every schedule, tune and next programme. */
    @Volatile var watershed = false

    /**
     * EPISODE ORDER (I-103, Settings > CHANNELS): the engine packs each day under it. A change takes effect when the
     * schedules are built again ([rebuildSchedules]): the order is in the day's fingerprint, so today is packed again.
     */
    var episodeOrder: EpisodeOrder
        get() = engine.episodeOrder
        set(value) { engine.episodeOrder = value }

    private fun poolNow(ch: GuideChannel, now: ZonedDateTime) = config.timeFilteredPool(ch.def, ch.pool, now.hour, watershed)

    /** Off the air until 9 PM because Watershed emptied it, not because it has nothing. */
    fun isWatershedHold(ch: GuideChannel, now: ZonedDateTime = ZonedDateTime.now()) =
        config.isWatershedHold(ch.def, ch.pool, now.hour, watershed)

    private fun lineupNow(now: ZonedDateTime) = channels.filter { !it.weather }.map { it.ref to poolNow(it, now) }

    /** The instant the engine is being asked about, so the lineup's pools are read at the guide's hour. */
    @Volatile private var askedAt: ZonedDateTime = ZonedDateTime.now()

    init {
        // Each day is packed across the guide's channels with the pools they air from, so one
        // title is never on two of them at once (the web tuner's guideLineup, AppState.channels).
        engine.setLineup { lineupNow(askedAt) }
    }

    private fun ZonedDateTime.sec() = toInstant().toEpochMilli() / 1000.0

    /** TunerView.buildAllSchedules: every channel at one instant, then conflicts resolved. */
    fun rebuildSchedules(now: ZonedDateTime = ZonedDateTime.now()) {
        askedAt = now
        val nowSec = now.sec()
        val raw = LinkedHashMap<Int, Schedule>()
        for (ch in channels) {
            if (ch.weather) continue
            val pool = poolNow(ch, now)
            if (pool.isEmpty()) continue
            engine.buildSchedule(ch.ref, pool, nowSec, serverKey)?.let { raw[ch.id] = it }
        }
        val resolved = engine.resolveConflicts(raw)
        // LOCAL WEATHER's row: hour-long blocks of the loop, outside the engine's packing (it has no pool and no manifest).
        val wx = weatherRow?.takeIf { w -> channels.any { it.id == w.channel.id } }
        schedules = if (wx == null) resolved else resolved + (wx.channel.id to weatherSchedule(wx))
        windowStartSec = Math.floorDiv(now.toEpochSecond(), 1800L) * 1800
        engine.pruneManifests(serverKey, now.toInstant().toEpochMilli())
    }

    /**
     * LOCAL WEATHER is an unlimited loop, not a run of programmes: its row is ONE entry that is on now at every time position, with no start
     * or end that means anything ([Weather.LOOP_START_SEC] to [Weather.LOOP_END_SEC]). The guide draws it as one bar across the whole programme
     * area, the cursor has no neighbour to step to, there is no UP NEXT, and the info panel shows no progress or times for it. Chad, 2026-11-16.
     */
    private fun weatherSchedule(w: WeatherRow): Schedule {
        val key = "weather-loop"
        val entry = ScheduleEntry(
            key,
            MediaItem(
                ratingKey = key, title = Weather.CHANNEL_NAME, type = "episode", duration = 60, episodeTitle = w.place().ifEmpty { null },
                seTag = w.temperature().ifEmpty { null }, summary = w.summary(), librarySource = "weather",
            ),
            Weather.LOOP_START_SEC, Weather.LOOP_END_SEC, isNowPlaying = true, isConflict = false,
        )
        return Schedule(listOf(entry), entry, null, 0.0, 0L)
    }

    /**
     * Minutes of the guide's window where a title is on more than one channel, out of the
     * minutes scheduled, for the log (scripts/qa/cross-channel-duplicates.mjs measures the same).
     */
    fun doubledMinutes(): Pair<Long, Long> {
        class Span(val ch: Int, val s: Long, val e: Long)
        val byKey = HashMap<String, MutableList<Span>>()
        var total = 0L
        for ((ch, schedule) in schedules) for (e in schedule.entries) {
            total += e.endSec - e.startSec
            byKey.getOrPut(e.item.ratingKey) { ArrayList() }.add(Span(ch, e.startSec, e.endSec))
        }
        var doubled = 0L
        for (spans in byKey.values) for (i in spans.indices) for (j in 0 until i) {
            val a = spans[i]; val b = spans[j]
            if (a.ch != b.ch) doubled += maxOf(0L, minOf(a.e, b.e) - maxOf(a.s, b.s))
        }
        return doubled / 60 to total / 60
    }

    /** What tuning in plays, and from where. */
    fun tune(ch: GuideChannel, now: ZonedDateTime = ZonedDateTime.now()): Pick? {
        askedAt = now
        val pool = poolNow(ch, now)
        return engine.tuneIn(ch.ref, pool, schedules[ch.id], now.sec(), serverKey)
            ?: pool.randomOrNull()?.let { Pick(it, 0) }
    }

    /** What plays when a programme ends (naturally, or after a failure: from where it is now). */
    fun next(ch: GuideChannel, ended: MediaItem?, fromNaturalEnd: Boolean, now: ZonedDateTime = ZonedDateTime.now()): Pick? {
        askedAt = now
        val pool = poolNow(ch, now)
        return engine.advancePick(ch.ref, pool, ended?.ratingKey, now.sec(), lineupNow(now), serverKey, fromNaturalEnd)
            ?: pool.randomOrNull()?.let { Pick(it, 0) }
    }

    companion object {
        /** Items filtered at a time, so only one slice's facts are held (I-153). */
        private const val FILTER_SLICE = 4096

        /** The stock FRANCHISES package (ids 100-106, CH 300-306); found franchises ride on its switch. */
        const val FRANCHISES_BUNDLE = "franchises"
        /** The sidebar's entry for the other collections (CollectionCategory.custom's bundle). */
        const val OTHER_COLLECTIONS_BUNDLE = "collections-custom"
        /** The server's franchise collections, which the stripe names with FRANCHISES when that package is on. */
        const val FRANCHISE_COLLECTIONS_BUNDLE = "collections-franchises"
    }
}
