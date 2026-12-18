' Country names to ISO 3166-1 codes, for the `countries` channel rule (THE TELLY bundle).
'
' Copyright (c) 2026 nostalgex-roku contributors, MIT License.
'
' Ported from docs/COUNTRY-RULE.md and scripts/nostalgex-channel-filter.cjs (countryCode). A title's country
' reaches the filter as the names a server lists (a Plex Country tag, a Jellyfin or Emby ProductionLocations
' entry) and as the codes TMDB gives (enrichment originCountries). One table reads both.
'
' The table is the `table` string of scripts/country-golden.json, verbatim (tests/CountryRuleTests.brs holds
' it to that file): entries split on |, a code before the colon, names after it split on /. A name is matched
' lower case, trimmed, runs of spaces collapsed; a bare code ("gb") matches its own code. The characters
' outside ASCII are written as Chr() so the source stays plain ASCII.

function NxCountryTableText() as String
    t = ""
    t = t + "AD:Andorra|AE:United Arab Emirates|AF:Afghanistan|AG:Antigua & Barbuda|AI:Anguilla|AL:Albania|"
    t = t + "AM:Armenia|AN:Netherlands Antilles|AO:Angola|AQ:Antarctica|AR:Argentina|AS:American Samoa|"
    t = t + "AT:Austria|AU:Australia|AW:Aruba|AZ:Azerbaijan|BA:Bosnia & Herzegovina|BB:Barbados|"
    t = t + "BD:Bangladesh|BE:Belgium|BF:Burkina Faso|BG:Bulgaria|BH:Bahrain|BI:Burundi|BJ:Benin|BM:Bermuda|"
    t = t + "BN:Brunei|BO:Bolivia|BR:Brazil|BS:Bahamas|BT:Bhutan|BU:Burma|BV:Bouvet Island|BW:Botswana|"
    t = t + "BY:Belarus|BZ:Belize|CA:Canada|CC:Cocos (Keeling) Islands|"
    t = t + "CD:Democratic Republic of the Congo (Kinshasa)|CF:Central African Republic|"
    t = t + "CG:Republic of the Congo (Brazzaville)|CH:Switzerland|CI:C" + Chr(244) + "te d" + Chr(8217) + "Ivoire|CK:Cook Islands|CL:Chile|"
    t = t + "CM:Cameroon|CN:China|CO:Colombia|CR:Costa Rica|CS:Serbia and Montenegro|CU:Cuba|CV:Cape Verde|"
    t = t + "CX:Christmas Island|CY:Cyprus|CZ:Czech Republic/Czechia|DE:Germany|DJ:Djibouti|DK:Denmark|"
    t = t + "DM:Dominica|DO:Dominican Republic|DZ:Algeria|EC:Ecuador|EE:Estonia|EG:Egypt|EH:Western Sahara|"
    t = t + "ER:Eritrea|ES:Spain|ET:Ethiopia|FI:Finland|FJ:Fiji|FK:Falkland Islands|FM:Micronesia|"
    t = t + "FO:Faroe Islands|FR:France|GA:Gabon|"
    t = t + "GB:United Kingdom/UK/U.K./Great Britain/Britain/England/Scotland/Wales/Northern Ireland|"
    t = t + "GD:Grenada|GE:Georgia|GF:French Guiana|GH:Ghana|GI:Gibraltar|GL:Greenland|GM:Gambia|GN:Guinea|"
    t = t + "GP:Guadeloupe|GQ:Equatorial Guinea|GR:Greece|GS:South Georgia & South Sandwich Islands|"
    t = t + "GT:Guatemala|GU:Guam|GW:Guinea-Bissau|GY:Guyana|HK:Hong Kong SAR China/Hong Kong|"
    t = t + "HM:Heard & McDonald Islands|HN:Honduras|HR:Croatia|HT:Haiti|HU:Hungary|ID:Indonesia|"
    t = t + "IE:Ireland/Republic of Ireland/" + Chr(201) + "ire/Eire|IL:Israel|IN:India|IO:British Indian Ocean Territory|"
    t = t + "IQ:Iraq|IR:Iran/Iran, Islamic Republic of|IS:Iceland|IT:Italy|JM:Jamaica|JO:Jordan|JP:Japan|"
    t = t + "KE:Kenya|KG:Kyrgyzstan|KH:Cambodia|KI:Kiribati|KM:Comoros|KN:St. Kitts & Nevis|"
    t = t + "KP:North Korea/Democratic People's Republic of Korea|"
    t = t + "KR:South Korea/Republic of Korea/Korea/Korea, Republic of|KW:Kuwait|KY:Cayman Islands|"
    t = t + "KZ:Kazakhstan|LA:Laos|LB:Lebanon|LC:St. Lucia|LI:Liechtenstein|LK:Sri Lanka|LR:Liberia|"
    t = t + "LS:Lesotho|LT:Lithuania|LU:Luxembourg|LV:Latvia|LY:Libya|MA:Morocco|MC:Monaco|MD:Moldova|"
    t = t + "ME:Montenegro|MG:Madagascar|MH:Marshall Islands|MK:Macedonia/North Macedonia|ML:Mali|"
    t = t + "MM:Myanmar (Burma)|MN:Mongolia|MO:Macau SAR China/Macau/Macao|MP:Northern Mariana Islands|"
    t = t + "MQ:Martinique|MR:Mauritania|MS:Montserrat|MT:Malta|MU:Mauritius|MV:Maldives|MW:Malawi|MX:Mexico|"
    t = t + "MY:Malaysia|MZ:Mozambique|NA:Namibia|NC:New Caledonia|NE:Niger|NF:Norfolk Island|NG:Nigeria|"
    t = t + "NI:Nicaragua|NL:Netherlands|NO:Norway|NP:Nepal|NR:Nauru|NU:Niue|NZ:New Zealand|OM:Oman|"
    t = t + "PA:Panama|PE:Peru|PF:French Polynesia|PG:Papua New Guinea|PH:Philippines|PK:Pakistan|PL:Poland|"
    t = t + "PM:St. Pierre & Miquelon|PN:Pitcairn Islands|PR:Puerto Rico|"
    t = t + "PS:Palestinian Territories/Palestine/Palestinian Territory|PT:Portugal|PW:Palau|PY:Paraguay|"
    t = t + "QA:Qatar|RE:R" + Chr(233) + "union|RO:Romania|RS:Serbia|RU:Russia/Russian Federation|RW:Rwanda|SA:Saudi Arabia|"
    t = t + "SB:Solomon Islands|SC:Seychelles|SD:Sudan|SE:Sweden|SG:Singapore|SH:St. Helena|SI:Slovenia|"
    t = t + "SJ:Svalbard & Jan Mayen|SK:Slovakia|SL:Sierra Leone|SM:San Marino|SN:Senegal|SO:Somalia|"
    t = t + "SR:Suriname|SS:South Sudan|ST:S" + Chr(227) + "o Tom" + Chr(233) + " & Pr" + Chr(237) + "ncipe|SU:Soviet Union/USSR|SV:El Salvador|SY:Syria|"
    t = t + "SZ:Eswatini (Swaziland)|TC:Turks & Caicos Islands|TD:Chad|TF:French Southern Territories|"
    t = t + "TG:Togo|TH:Thailand|TJ:Tajikistan|TK:Tokelau|TL:Timor-Leste|TM:Turkmenistan|TN:Tunisia|TO:Tonga|"
    t = t + "TP:East Timor|TR:Turkey|TT:Trinidad & Tobago|TV:Tuvalu|TW:Taiwan/Taiwan, Province of China|"
    t = t + "TZ:Tanzania|UA:Ukraine|UG:Uganda|UM:U.S. Outlying Islands|"
    t = t + "US:United States/United States of America/USA/U.S.A./U.S./America|UY:Uruguay|UZ:Uzbekistan|"
    t = t + "VA:Vatican City|VC:St. Vincent & Grenadines|VE:Venezuela|VG:British Virgin Islands|"
    t = t + "VI:U.S. Virgin Islands|VN:Vietnam/Viet Nam|VU:Vanuatu|WF:Wallis & Futuna|WS:Samoa|"
    t = t + "XC:Czechoslovakia|XG:East Germany|XK:Kosovo|YE:Yemen|YT:Mayotte|YU:Yugoslavia|ZA:South Africa|"
    t = t + "ZM:Zambia|ZR:Zaire|ZW:Zimbabwe"
    return t
end function

' { <lower case name or code>: <code> }, built on first use and kept. A later entry wins, as the web engine's Map.
function NxCountryByName() as Object
    g = GetGlobalAA()
    map = g.nxCountryByName
    if map = invalid then
        map = {}
        for each entry in NxCountryTableText().Split("|")
            at = Instr(1, entry, ":")
            if at > 1 then
                code = Left(entry, at - 1)
                map[LCase(code)] = code
                for each name in Mid(entry, at + 1).Split("/")
                    map[NxCountryKey(name)] = code
                end for
            end if
        end for
        g.nxCountryByName = map
    end if
    return map
end function

' The lookup key of a name: trimmed, runs of white space one space, lower case.
function NxCountryKey(raw as String) as String
    out = ""
    gap = false
    for i = 1 to Len(raw)
        c = Asc(Mid(raw, i, 1))
        if c = 32 or (c >= 9 and c <= 13) or c = 160 then
            gap = out <> ""
        else
            if gap then out = out + " "
            gap = false
            out = out + Mid(raw, i, 1)
        end if
    end for
    return LCase(out)
end function

' One country as an ISO code ("United Kingdom", "UK", "gb"), or invalid when it is not a string or not in the table.
function NxCountryCode(raw as Dynamic) as Dynamic
    if not NxIsString(raw) then return invalid
    key = NxCountryKey(raw)
    if key = "" then return invalid
    return NxCountryByName()[key]
end function

' The table's first name for a code ("GB" is "United Kingdom"), or invalid. The requirements screen's "From:" line.
function NxCountryName(raw as Dynamic) as Dynamic
    g = GetGlobalAA()
    names = g.nxCountryFirstName
    if names = invalid then
        names = {}
        for each entry in NxCountryTableText().Split("|")
            at = Instr(1, entry, ":")
            if at > 1 then names[UCase(Left(entry, at - 1))] = Mid(entry, at + 1).Split("/")[0]
        end for
        g.nxCountryFirstName = names
    end if
    return names[UCase(NxToStr(raw).Trim())]
end function
