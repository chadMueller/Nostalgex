package com.muellhaus.nostalgex.engine

/**
 * The `countries` channel rule (docs/COUNTRY-RULE.md, THE TELLY): a gate. A channel that sets it takes only titles from
 * those countries, whatever else matches. Mirrors Nostalgex/Nostalgex/Models/CountryRule.swift and the web engine's
 * `countriesMatch` (scripts/nostalgex-channel-filter.cjs); all read scripts/country-golden.json (CountryRuleGoldenTest).
 *
 *  - A show (its episodes): the countries the server lists for the show, else TMDB's origin countries. Any one in the list passes.
 *  - A film: TMDB's origin countries first, else the server's. Every one must be in the list.
 *  - No country anywhere: no match. A name the table does not know never counts as a listed country.
 */
object CountryRule {
    /** `CODE:Name/Other name|CODE:...`, verbatim from the golden file's `table` (the cases check it). */
    const val TABLE: String =
        "AD:Andorra|AE:United Arab Emirates|AF:Afghanistan|AG:Antigua & Barbuda|AI:Anguilla|AL:Albania|" +
        "AM:Armenia|AN:Netherlands Antilles|AO:Angola|AQ:Antarctica|AR:Argentina|AS:American Samoa|" +
        "AT:Austria|AU:Australia|AW:Aruba|AZ:Azerbaijan|BA:Bosnia & Herzegovina|BB:Barbados|BD:Bangladesh|" +
        "BE:Belgium|BF:Burkina Faso|BG:Bulgaria|BH:Bahrain|BI:Burundi|BJ:Benin|BM:Bermuda|BN:Brunei|" +
        "BO:Bolivia|BR:Brazil|BS:Bahamas|BT:Bhutan|BU:Burma|BV:Bouvet Island|BW:Botswana|BY:Belarus|" +
        "BZ:Belize|CA:Canada|CC:Cocos (Keeling) Islands|CD:Democratic Republic of the Congo (Kinshasa)|" +
        "CF:Central African Republic|CG:Republic of the Congo (Brazzaville)|CH:Switzerland|CI:Côte d’Ivoire|" +
        "CK:Cook Islands|CL:Chile|CM:Cameroon|CN:China|CO:Colombia|CR:Costa Rica|CS:Serbia and Montenegro|" +
        "CU:Cuba|CV:Cape Verde|CX:Christmas Island|CY:Cyprus|CZ:Czech Republic/Czechia|DE:Germany|" +
        "DJ:Djibouti|DK:Denmark|DM:Dominica|DO:Dominican Republic|DZ:Algeria|EC:Ecuador|EE:Estonia|EG:Egypt|" +
        "EH:Western Sahara|ER:Eritrea|ES:Spain|ET:Ethiopia|FI:Finland|FJ:Fiji|FK:Falkland Islands|" +
        "FM:Micronesia|FO:Faroe Islands|FR:France|GA:Gabon|" +
        "GB:United Kingdom/UK/U.K./Great Britain/Britain/England/Scotland/Wales/Northern Ireland|GD:Grenada|" +
        "GE:Georgia|GF:French Guiana|GH:Ghana|GI:Gibraltar|GL:Greenland|GM:Gambia|GN:Guinea|GP:Guadeloupe|" +
        "GQ:Equatorial Guinea|GR:Greece|GS:South Georgia & South Sandwich Islands|GT:Guatemala|GU:Guam|" +
        "GW:Guinea-Bissau|GY:Guyana|HK:Hong Kong SAR China/Hong Kong|HM:Heard & McDonald Islands|HN:Honduras|" +
        "HR:Croatia|HT:Haiti|HU:Hungary|ID:Indonesia|IE:Ireland/Republic of Ireland/Éire/Eire|IL:Israel|" +
        "IN:India|IO:British Indian Ocean Territory|IQ:Iraq|IR:Iran/Iran, Islamic Republic of|IS:Iceland|" +
        "IT:Italy|JM:Jamaica|JO:Jordan|JP:Japan|KE:Kenya|KG:Kyrgyzstan|KH:Cambodia|KI:Kiribati|KM:Comoros|" +
        "KN:St. Kitts & Nevis|KP:North Korea/Democratic People's Republic of Korea|" +
        "KR:South Korea/Republic of Korea/Korea/Korea, Republic of|KW:Kuwait|KY:Cayman Islands|KZ:Kazakhstan|" +
        "LA:Laos|LB:Lebanon|LC:St. Lucia|LI:Liechtenstein|LK:Sri Lanka|LR:Liberia|LS:Lesotho|LT:Lithuania|" +
        "LU:Luxembourg|LV:Latvia|LY:Libya|MA:Morocco|MC:Monaco|MD:Moldova|ME:Montenegro|MG:Madagascar|" +
        "MH:Marshall Islands|MK:Macedonia/North Macedonia|ML:Mali|MM:Myanmar (Burma)|MN:Mongolia|" +
        "MO:Macau SAR China/Macau/Macao|MP:Northern Mariana Islands|MQ:Martinique|MR:Mauritania|" +
        "MS:Montserrat|MT:Malta|MU:Mauritius|MV:Maldives|MW:Malawi|MX:Mexico|MY:Malaysia|MZ:Mozambique|" +
        "NA:Namibia|NC:New Caledonia|NE:Niger|NF:Norfolk Island|NG:Nigeria|NI:Nicaragua|NL:Netherlands|" +
        "NO:Norway|NP:Nepal|NR:Nauru|NU:Niue|NZ:New Zealand|OM:Oman|PA:Panama|PE:Peru|PF:French Polynesia|" +
        "PG:Papua New Guinea|PH:Philippines|PK:Pakistan|PL:Poland|PM:St. Pierre & Miquelon|" +
        "PN:Pitcairn Islands|PR:Puerto Rico|PS:Palestinian Territories/Palestine/Palestinian Territory|" +
        "PT:Portugal|PW:Palau|PY:Paraguay|QA:Qatar|RE:Réunion|RO:Romania|RS:Serbia|" +
        "RU:Russia/Russian Federation|RW:Rwanda|SA:Saudi Arabia|SB:Solomon Islands|SC:Seychelles|SD:Sudan|" +
        "SE:Sweden|SG:Singapore|SH:St. Helena|SI:Slovenia|SJ:Svalbard & Jan Mayen|SK:Slovakia|" +
        "SL:Sierra Leone|SM:San Marino|SN:Senegal|SO:Somalia|SR:Suriname|SS:South Sudan|" +
        "ST:São Tomé & Príncipe|SU:Soviet Union/USSR|SV:El Salvador|SY:Syria|SZ:Eswatini (Swaziland)|" +
        "TC:Turks & Caicos Islands|TD:Chad|TF:French Southern Territories|TG:Togo|TH:Thailand|TJ:Tajikistan|" +
        "TK:Tokelau|TL:Timor-Leste|TM:Turkmenistan|TN:Tunisia|TO:Tonga|TP:East Timor|TR:Turkey|" +
        "TT:Trinidad & Tobago|TV:Tuvalu|TW:Taiwan/Taiwan, Province of China|TZ:Tanzania|UA:Ukraine|UG:Uganda|" +
        "UM:U.S. Outlying Islands|US:United States/United States of America/USA/U.S.A./U.S./America|" +
        "UY:Uruguay|UZ:Uzbekistan|VA:Vatican City|VC:St. Vincent & Grenadines|VE:Venezuela|" +
        "VG:British Virgin Islands|VI:U.S. Virgin Islands|VN:Vietnam/Viet Nam|VU:Vanuatu|WF:Wallis & Futuna|" +
        "WS:Samoa|XC:Czechoslovakia|XG:East Germany|XK:Kosovo|YE:Yemen|YT:Mayotte|YU:Yugoslavia|" +
        "ZA:South Africa|ZM:Zambia|ZR:Zaire|ZW:Zimbabwe"

    private val BY_NAME: Map<String, String> by lazy {
        val m = HashMap<String, String>()
        for (entry in TABLE.split("|")) {
            val colon = entry.indexOf(':')
            if (colon < 0) continue
            val code = entry.substring(0, colon)
            m[code.lowercase()] = code
            for (n in entry.substring(colon + 1).split("/")) m[n.lowercase()] = code
        }
        m
    }

    private val FIRST_NAME: Map<String, String> by lazy {
        TABLE.split("|").mapNotNull { e -> e.indexOf(':').takeIf { it > 0 }?.let { c -> e.substring(0, c) to e.substring(c + 1).split("/").first() } }.toMap()
    }

    /** The table's first name for a code ("GB" is "United Kingdom"), or null. */
    fun name(code: String?): String? = FIRST_NAME[code?.trim()?.uppercase().orEmpty()]

    /** ISO 3166-1 code for a country name or code ("United Kingdom", "UK", "gb"): lower case, trimmed, runs of spaces collapsed. Null when unknown. */
    fun code(raw: String?): String? {
        if (raw == null) return null
        val key = raw.trim().replace(Regex("\\s+"), " ").lowercase()
        if (key.isEmpty()) return null
        return BY_NAME[key]
    }

    /** True when the item's country passes `rules.countries`. An empty or missing list is no gate. */
    fun matches(item: MediaItem, countries: List<String>?): Boolean {
        val want = countries.orEmpty().map { it.trim().uppercase() }.filter { it.isNotEmpty() }.toSet()
        if (want.isEmpty()) return true
        val server = item.countries.map(::code)
        val tmdb = item.enrichment?.originCountries.orEmpty().map(::code)
        if (item.type == "episode") {
            val known = (if (server.any { it != null }) server else tmdb).filterNotNull()
            return known.any { it in want }
        }
        val list = if (tmdb.isNotEmpty()) tmdb else server
        return list.isNotEmpty() && list.all { it != null && it in want }
    }
}
