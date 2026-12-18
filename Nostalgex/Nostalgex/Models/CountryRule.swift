import Foundation

/// The country rule (`ChannelRules.countries`, docs/COUNTRY-RULE.md). A gate: a channel that sets it takes only
/// titles from those countries, whatever else matches.
///
/// Where the country comes from:
/// - A show (its episodes): the countries the server lists for the show (Plex `Country`, Jellyfin and Emby
///   `ProductionLocations`), else TMDB's `origin_country` from enrichment (`MediaEnrichment.originCountries`).
///   Matches when ANY of them is in the list. On a real library the server's show country agreed with TMDB's
///   origin country for 147 of 147 shows.
/// - A film: TMDB's `origin_country` first, else the server's countries. Matches only when EVERY one of them is in
///   the list. A server lists a film's production countries, which name a British studio for most US films shot
///   in the UK; measured on a real library, "any production country is GB, IE, AU or NZ" took 215 films, "every
///   TMDB origin country is" took 48.
/// - No country anywhere: no match. A name the table does not know never counts as a listed country.
///
/// Never the viewer's own location. Mirrors `countriesMatch` in scripts/nostalgex-channel-filter.cjs; both run
/// scripts/country-golden.json (`CountryRuleGoldenTests`).
enum CountryRule {
    /// `CODE:Name/Other name|...`, from TMDB's country list plus the names servers use. Identical in every engine
    /// (the golden file's `table`).
    static let table: String = [
        "AD:Andorra|AE:United Arab Emirates|AF:Afghanistan|AG:Antigua & Barbuda|AI:Anguilla|AL:Albania|",
        "AM:Armenia|AN:Netherlands Antilles|AO:Angola|AQ:Antarctica|AR:Argentina|AS:American Samoa|",
        "AT:Austria|AU:Australia|AW:Aruba|AZ:Azerbaijan|BA:Bosnia & Herzegovina|BB:Barbados|BD:Bangladesh|",
        "BE:Belgium|BF:Burkina Faso|BG:Bulgaria|BH:Bahrain|BI:Burundi|BJ:Benin|BM:Bermuda|BN:Brunei|",
        "BO:Bolivia|BR:Brazil|BS:Bahamas|BT:Bhutan|BU:Burma|BV:Bouvet Island|BW:Botswana|BY:Belarus|",
        "BZ:Belize|CA:Canada|CC:Cocos (Keeling) Islands|CD:Democratic Republic of the Congo (Kinshasa)|",
        "CF:Central African Republic|CG:Republic of the Congo (Brazzaville)|CH:Switzerland|CI:Côte d’Ivoire|",
        "CK:Cook Islands|CL:Chile|CM:Cameroon|CN:China|CO:Colombia|CR:Costa Rica|CS:Serbia and Montenegro|",
        "CU:Cuba|CV:Cape Verde|CX:Christmas Island|CY:Cyprus|CZ:Czech Republic/Czechia|DE:Germany|",
        "DJ:Djibouti|DK:Denmark|DM:Dominica|DO:Dominican Republic|DZ:Algeria|EC:Ecuador|EE:Estonia|EG:Egypt|",
        "EH:Western Sahara|ER:Eritrea|ES:Spain|ET:Ethiopia|FI:Finland|FJ:Fiji|FK:Falkland Islands|",
        "FM:Micronesia|FO:Faroe Islands|FR:France|GA:Gabon|",
        "GB:United Kingdom/UK/U.K./Great Britain/Britain/England/Scotland/Wales/Northern Ireland|GD:Grenada|",
        "GE:Georgia|GF:French Guiana|GH:Ghana|GI:Gibraltar|GL:Greenland|GM:Gambia|GN:Guinea|GP:Guadeloupe|",
        "GQ:Equatorial Guinea|GR:Greece|GS:South Georgia & South Sandwich Islands|GT:Guatemala|GU:Guam|",
        "GW:Guinea-Bissau|GY:Guyana|HK:Hong Kong SAR China/Hong Kong|HM:Heard & McDonald Islands|HN:Honduras|",
        "HR:Croatia|HT:Haiti|HU:Hungary|ID:Indonesia|IE:Ireland/Republic of Ireland/Éire/Eire|IL:Israel|",
        "IN:India|IO:British Indian Ocean Territory|IQ:Iraq|IR:Iran/Iran, Islamic Republic of|IS:Iceland|",
        "IT:Italy|JM:Jamaica|JO:Jordan|JP:Japan|KE:Kenya|KG:Kyrgyzstan|KH:Cambodia|KI:Kiribati|KM:Comoros|",
        "KN:St. Kitts & Nevis|KP:North Korea/Democratic People's Republic of Korea|",
        "KR:South Korea/Republic of Korea/Korea/Korea, Republic of|KW:Kuwait|KY:Cayman Islands|KZ:Kazakhstan|",
        "LA:Laos|LB:Lebanon|LC:St. Lucia|LI:Liechtenstein|LK:Sri Lanka|LR:Liberia|LS:Lesotho|LT:Lithuania|",
        "LU:Luxembourg|LV:Latvia|LY:Libya|MA:Morocco|MC:Monaco|MD:Moldova|ME:Montenegro|MG:Madagascar|",
        "MH:Marshall Islands|MK:Macedonia/North Macedonia|ML:Mali|MM:Myanmar (Burma)|MN:Mongolia|",
        "MO:Macau SAR China/Macau/Macao|MP:Northern Mariana Islands|MQ:Martinique|MR:Mauritania|",
        "MS:Montserrat|MT:Malta|MU:Mauritius|MV:Maldives|MW:Malawi|MX:Mexico|MY:Malaysia|MZ:Mozambique|",
        "NA:Namibia|NC:New Caledonia|NE:Niger|NF:Norfolk Island|NG:Nigeria|NI:Nicaragua|NL:Netherlands|",
        "NO:Norway|NP:Nepal|NR:Nauru|NU:Niue|NZ:New Zealand|OM:Oman|PA:Panama|PE:Peru|PF:French Polynesia|",
        "PG:Papua New Guinea|PH:Philippines|PK:Pakistan|PL:Poland|PM:St. Pierre & Miquelon|",
        "PN:Pitcairn Islands|PR:Puerto Rico|PS:Palestinian Territories/Palestine/Palestinian Territory|",
        "PT:Portugal|PW:Palau|PY:Paraguay|QA:Qatar|RE:Réunion|RO:Romania|RS:Serbia|",
        "RU:Russia/Russian Federation|RW:Rwanda|SA:Saudi Arabia|SB:Solomon Islands|SC:Seychelles|SD:Sudan|",
        "SE:Sweden|SG:Singapore|SH:St. Helena|SI:Slovenia|SJ:Svalbard & Jan Mayen|SK:Slovakia|",
        "SL:Sierra Leone|SM:San Marino|SN:Senegal|SO:Somalia|SR:Suriname|SS:South Sudan|",
        "ST:São Tomé & Príncipe|SU:Soviet Union/USSR|SV:El Salvador|SY:Syria|SZ:Eswatini (Swaziland)|",
        "TC:Turks & Caicos Islands|TD:Chad|TF:French Southern Territories|TG:Togo|TH:Thailand|TJ:Tajikistan|",
        "TK:Tokelau|TL:Timor-Leste|TM:Turkmenistan|TN:Tunisia|TO:Tonga|TP:East Timor|TR:Turkey|",
        "TT:Trinidad & Tobago|TV:Tuvalu|TW:Taiwan/Taiwan, Province of China|TZ:Tanzania|UA:Ukraine|UG:Uganda|",
        "UM:U.S. Outlying Islands|US:United States/United States of America/USA/U.S.A./U.S./America|",
        "UY:Uruguay|UZ:Uzbekistan|VA:Vatican City|VC:St. Vincent & Grenadines|VE:Venezuela|",
        "VG:British Virgin Islands|VI:U.S. Virgin Islands|VN:Vietnam/Viet Nam|VU:Vanuatu|WF:Wallis & Futuna|",
        "WS:Samoa|XC:Czechoslovakia|XG:East Germany|XK:Kosovo|YE:Yemen|YT:Mayotte|YU:Yugoslavia|",
        "ZA:South Africa|ZM:Zambia|ZR:Zaire|ZW:Zimbabwe",
    ].joined()

    private static let parsed: (byName: [String: String], firstName: [String: String]) = {
        var byName: [String: String] = [:]
        var firstName: [String: String] = [:]
        for entry in table.split(separator: "|") {
            let pair = entry.split(separator: ":", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            let code = pair[0]
            let names = pair[1].split(separator: "/").map(String.init)
            byName[code.lowercased()] = code
            for name in names { byName[name.lowercased()] = code }
            if let first = names.first { firstName[code] = first }
        }
        return (byName, firstName)
    }()

    /// ISO 3166-1 code for a country name or code ("United Kingdom", "UK", "gb"), or nil. Case, surrounding space
    /// and runs of spaces do not matter.
    static func code(for raw: String?) -> String? {
        guard let raw else { return nil }
        let key = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ").lowercased()
        guard !key.isEmpty else { return nil }
        return parsed.byName[key]
    }

    /// The table's first name for a code ("GB" is "United Kingdom"), or nil.
    static func name(forCode code: String) -> String? {
        parsed.firstName[code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()]
    }

    /// The rule's codes as the gate compares them: upper case, empty ones dropped.
    static func wanted(_ countries: [String]?) -> Set<String> {
        Set((countries ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })
    }

    /// True when the title passes a rule asking for `want` (from `wanted`). An empty `want` is no gate.
    /// `serverCountries`: the names the server lists (`PlexMediaItem.countries`). `originCountries`: TMDB's codes
    /// from enrichment, nil when unknown.
    static func matches(isEpisode: Bool, serverCountries: [String]?, originCountries: [String]?, want: Set<String>) -> Bool {
        guard !want.isEmpty else { return true }
        let server = (serverCountries ?? []).map { code(for: $0) }
        let tmdb = (originCountries ?? []).map { code(for: $0) }
        if isEpisode {
            let known = (server.contains { $0 != nil } ? server : tmdb).compactMap { $0 }
            return known.contains { want.contains($0) }
        }
        let list = tmdb.isEmpty ? server : tmdb
        return !list.isEmpty && list.allSatisfy { $0.map(want.contains) ?? false }
    }

    static func matches(_ item: PlexMediaItem, enrichment: MediaEnrichment?, want: Set<String>) -> Bool {
        matches(isEpisode: item.type == .episode, serverCountries: item.countries,
                originCountries: enrichment?.originCountries, want: want)
    }
}
