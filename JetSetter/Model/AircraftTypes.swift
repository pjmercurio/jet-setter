import Foundation

/// Typical figures for common airliner types, keyed by ICAO type code
/// (what planes broadcast, e.g. "A21N", "B38M"). Ranges and seats vary with
/// each airline's layout; these are the usual published values.
struct AircraftType {
    var name: String
    var maker: String
    var firstFlight: Int
    /// Typical seats in airline service, e.g. "180–244".
    var seats: String
    var rangeKm: Int
    /// "Mach 0.78" for jets, knots for turboprops.
    var cruise: String
    var lengthM: Double
    var wingspanM: Double
    /// Maximum takeoff weight, tonnes.
    var mtowT: Double
    var engines: String
    var fact: String

    /// "Wide-body twinjet", "Regional jet", "Turboprop"…
    var category: String {
        if engines.contains("turboprop") { return "Twin turboprop" }
        let count = engines.first.flatMap { Int(String($0)) } ?? 2
        let jets = [2: "twinjet", 3: "trijet", 4: "four-engined jet"][count] ?? "jet"
        if wingspanM >= 47 { return "Wide-body \(jets)" }
        if maker == "Embraer" || name.hasPrefix("CRJ") { return "Regional \(jets)" }
        return "Narrow-body \(jets)"
    }

    /// The main fact and a couple more.
    var facts: [String] { [fact] + (Self.moreFacts[["E75S": "E75L", "AT75": "AT76"][code] ?? code] ?? []) }

    private static let moreFacts: [String: [String]] = [
        "BCS1": ["First flew in September 2013 from Mirabel, near Montreal.",
                 "Its geared turbofans have a gearbox that lets the big fan spin slower than the turbine, making them much quieter."],
        "BCS3": ["Built in Mirabel, Canada, and Mobile, Alabama.",
                 "Delta, JetBlue and Air Canada are among its biggest operators."],
        "A319": ["Shares its cockpit and type rating with the rest of the A320 family, so pilots can switch between them.",
                 "Nearly 1,500 of the original A319 were delivered."],
        "A320": ["Its cockpit design carried over to the A330 and A340, so pilots can cross-qualify quickly.",
                 "In 2019 the A320 family overtook the 737 as the airliner family with the most orders."],
        "A321": ["Its fuselage is about 7 m longer than the A320's.",
                 "It was the first A320 family model built in Hamburg rather than Toulouse."],
        "A19N": ["It has the A320neo's engines and cabin in a shorter body.",
                 "First flew in March 2017 from Hamburg."],
        "A20N": ["First flew in September 2014 from Toulouse.",
                 "Lufthansa received the first one in January 2016."],
        "A21N": ["Virgin America flew the first one in 2017.",
                 "The long-range XLR version carries extra fuel in a tank built into the fuselage."],
        "A332": ["Air forces fly a tanker version, the A330 MRTT, to refuel other aircraft in flight.",
                 "Shorter than the A330-300, it flies about 1,700 km further."],
        "A333": ["The first A330 version, it first flew in November 1992.",
                 "Many older A330-300s have been converted into freighters."],
        "A339": ["Its wingspan is nearly 4 m wider than older A330s.",
                 "TAP Air Portugal was the first airline to fly it, in 2018."],
        "A359": ["Singapore Airlines flies an ultra-long-range version nonstop between Singapore and New York, among the longest flights in the world.",
                 "Qatar Airways flew the first A350 passenger service in 2015."],
        "A35K": ["Qantas ordered special versions for nonstop Sydney–London and Sydney–New York flights.",
                 "It's 7 m longer than the A350-900."],
        "A388": ["Emirates flies about half of all A380s ever built.",
                 "Only 251 were built."],
        "B737": ["Part of the 737 \"Next Generation\" family introduced in the late 1990s.",
                 "The US Navy flies a version of it as the C-40 Clipper."],
        "B738": ["Ryanair's fleet is made up almost entirely of 737s.",
                 "The US Navy's P-8 Poseidon patrol aircraft is based on it."],
        "B739": ["The longest of the 737 Next Generation models.",
                 "Delta and United are among its biggest operators."],
        "B37M": ["Like all MAX versions, it shares a type rating with earlier 737s.",
                 "It's about 6.6 m shorter than the MAX 9."],
        "B38M": ["The MAX was grounded worldwide from March 2019 to late 2020 after two fatal accidents.",
                 "Ryanair's high-density version, the MAX 8-200, seats up to 197."],
        "B39M": ["Alaska Airlines and United are its biggest operators.",
                 "It's about 2.7 m longer than the MAX 8."],
        "B752": ["Production ended in 2004 after 1,050 757s were built.",
                 "The US Air Force's C-32, often used as Air Force Two, is a 757-200."],
        "B753": ["Condor of Germany was its first operator, in 1999.",
                 "In the US, Delta and United flew most of them."],
        "B763": ["The 767 led the way for twin-engined jets flying across oceans under ETOPS rules.",
                 "The US Air Force's KC-46 Pegasus tanker is based on the 767."],
        "B764": ["Only 38 were built.",
                 "It's about 6.5 m longer than the 767-300ER."],
        "B772": ["United flew the first 777 passenger flight in June 1995.",
                 "It was Boeing's first airliner with fly-by-wire controls."],
        "B77L": ["It can carry extra fuel tanks in its cargo hold for its very long range.",
                 "It was built for routes too long for any other twinjet of its time."],
        "B77W": ["Its main landing gear has six wheels on each leg.",
                 "Over 800 have been delivered, making it the most popular 777."],
        "B788": ["All Nippon Airways flew the first 787 passenger flight in 2011.",
                 "Its flexible composite wings bend upwards noticeably in flight."],
        "B789": ["The most popular version of the 787.",
                 "Air New Zealand was the first airline to fly it, in 2014."],
        "B78X": ["Singapore Airlines was the first airline to fly it, in 2018.",
                 "It's 5.5 m longer than the 787-9."],
        "B744": ["Boeing built 694 of them, more than any other 747 version.",
                 "The famous hump holds the cockpit and an upper-deck cabin."],
        "B748": ["Lufthansa was the first airline to fly the passenger version, in 2012.",
                 "The next US Air Force One aircraft are being built from 747-8s."],
        "E170": ["The first E-Jet, it entered service with LOT Polish Airlines in 2004.",
                 "Built in São José dos Campos, Brazil."],
        "E75L": ["Flown widely by American Eagle, Delta Connection and United Express.",
                 "More than 800 have been delivered, most of them to US regional airlines."],
        "E190": ["JetBlue was an early operator, flying it from 2005.",
                 "Its 2-2 seating means there are no middle seats."],
        "E195": ["Azul in Brazil and Flybe in the UK were among its biggest operators.",
                 "Its 2-2 seating means there are no middle seats."],
        "E290": ["Its new wing is about 5 m wider than the original E190's.",
                 "Widerøe of Norway was the first airline to fly it, in 2018."],
        "E295": ["The largest airliner Embraer has built.",
                 "Azul was the first airline to fly it, in 2019."],
        "CRJ2": ["About 1,000 CRJ100s and CRJ200s were built.",
                 "Its 2-2 cabin is narrow, with tight overhead bins."],
        "CRJ7": ["Unlike the CRJ200, its wing has leading-edge slats for slower, steeper approaches.",
                 "Brit Air of France was an early operator."],
        "CRJ9": ["Regional partners of Delta and American fly many of them.",
                 "It's about 3.7 m longer than the CRJ700."],
        "CRJX": ["Air Nostrum of Spain was its launch customer.",
                 "The last and largest member of the CRJ family."],
        "DH8D": ["The \"Q\" in its old name, Q400, stood for quiet: it has active noise and vibration control.",
                 "Horizon Air and Porter Airlines have been major operators."],
        "AT72": ["ATR is a joint venture of Airbus and Italy's Leonardo.",
                 "Built in Toulouse, France."],
        "AT76": ["ATR is a joint venture of Airbus and Italy's Leonardo.",
                 "Its glass cockpit has five large screens."],
        "B712": ["Hawaiian Airlines and Delta have been its biggest operators.",
                 "Only 156 were built."],
        "MD11": ["It was the last widebody McDonnell Douglas built before merging with Boeing in 1997.",
                 "Its third engine sits at the base of the tail fin."],
    ]

    /// Highest certified cruising altitude, feet.
    var ceilingFt: Int? { Self.ceilings[code] }
    /// Its ICAO code, filled in by `lookup`.
    var code = ""

    private static let ceilings: [String: Int] = [
        "BCS1": 41_000, "BCS3": 41_000, "A319": 39_800, "A320": 39_800, "A321": 39_800,
        "A19N": 39_800, "A20N": 39_800, "A21N": 39_800, "A332": 41_450, "A333": 41_450, "A339": 41_450,
        "A359": 43_100, "A35K": 41_450, "A388": 43_100, "B737": 41_000, "B738": 41_000, "B739": 41_000,
        "B37M": 41_000, "B38M": 41_000, "B39M": 41_000, "B752": 42_000, "B753": 42_000, "B763": 43_100,
        "B764": 43_100, "B772": 43_100, "B77L": 43_100, "B77W": 43_100, "B788": 43_000, "B789": 43_000,
        "B78X": 41_100, "B744": 45_100, "B748": 43_100, "E170": 41_000, "E75L": 41_000, "E75S": 41_000,
        "E190": 41_000, "E195": 41_000, "E290": 41_000, "E295": 41_000, "CRJ2": 41_000, "CRJ7": 41_000,
        "CRJ9": 41_000, "CRJX": 41_000, "DH8D": 27_000, "AT72": 25_000, "AT76": 25_000, "AT75": 25_000,
        "B712": 37_000, "MD11": 42_000,
    ]

    static func lookup(_ code: String?) -> AircraftType? {
        guard let code, var t = all[code.uppercased()] else { return nil }
        t.code = code.uppercased()
        return t
    }

    // swiftlint:disable line_length
    static let all: [String: AircraftType] = {
        var t: [String: AircraftType] = [:]
        // Airbus A220
        t["BCS1"] = .init(name: "A220-100", maker: "Airbus", firstFlight: 2013, seats: "100–135", rangeKm: 6_390, cruise: "Mach 0.78", lengthM: 35.0, wingspanM: 35.1, mtowT: 63.1, engines: "2 × Pratt & Whitney PW1500G geared turbofans", fact: "Designed by Bombardier as the CSeries; Airbus took it over in 2018 and renamed it.")
        t["BCS3"] = .init(name: "A220-300", maker: "Airbus", firstFlight: 2015, seats: "120–160", rangeKm: 6_300, cruise: "Mach 0.78", lengthM: 38.7, wingspanM: 35.1, mtowT: 70.9, engines: "2 × Pratt & Whitney PW1500G geared turbofans", fact: "Its 2-3 seating means most passengers get a window or an aisle, and the middle seat is a little wider.")
        // Airbus A320 family
        t["A319"] = .init(name: "A319", maker: "Airbus", firstFlight: 1995, seats: "124–156", rangeKm: 6_900, cruise: "Mach 0.78", lengthM: 33.8, wingspanM: 35.8, mtowT: 75.5, engines: "2 × CFM56-5B or IAE V2500", fact: "A shortened A320; it's also popular as a private and government jet (the ACJ319).")
        t["A320"] = .init(name: "A320", maker: "Airbus", firstFlight: 1987, seats: "150–186", rangeKm: 6_100, cruise: "Mach 0.78", lengthM: 37.6, wingspanM: 35.8, mtowT: 78.0, engines: "2 × CFM56-5B or IAE V2500", fact: "The first airliner with digital fly-by-wire controls and side-stick controllers instead of yokes.")
        t["A321"] = .init(name: "A321", maker: "Airbus", firstFlight: 1993, seats: "185–236", rangeKm: 5_950, cruise: "Mach 0.78", lengthM: 44.5, wingspanM: 35.8, mtowT: 93.5, engines: "2 × CFM56-5B or IAE V2500", fact: "The stretched A320, built with double-slotted flaps to handle its extra weight.")
        t["A19N"] = .init(name: "A319neo", maker: "Airbus", firstFlight: 2017, seats: "120–160", rangeKm: 6_850, cruise: "Mach 0.78", lengthM: 33.8, wingspanM: 35.8, mtowT: 75.5, engines: "2 × CFM LEAP-1A or Pratt & Whitney PW1100G", fact: "The rarest of the neo family; most airlines chose the bigger A320neo or A321neo.")
        t["A20N"] = .init(name: "A320neo", maker: "Airbus", firstFlight: 2014, seats: "150–194", rangeKm: 6_300, cruise: "Mach 0.78", lengthM: 37.6, wingspanM: 35.8, mtowT: 79.0, engines: "2 × CFM LEAP-1A or Pratt & Whitney PW1100G", fact: "\"neo\" means New Engine Option: bigger, more efficient engines and wingtip sharklets cut fuel burn by about 15–20%.")
        t["A21N"] = .init(name: "A321neo", maker: "Airbus", firstFlight: 2016, seats: "180–244", rangeKm: 7_400, cruise: "Mach 0.78", lengthM: 44.5, wingspanM: 35.8, mtowT: 97.0, engines: "2 × CFM LEAP-1A or Pratt & Whitney PW1100G", fact: "Airbus's best-selling model; the long-range XLR version can fly single-aisle across the Atlantic and beyond.")
        // Airbus widebodies
        t["A332"] = .init(name: "A330-200", maker: "Airbus", firstFlight: 1997, seats: "220–260", rangeKm: 13_450, cruise: "Mach 0.82", lengthM: 58.8, wingspanM: 60.3, mtowT: 242, engines: "2 × GE CF6-80E, Pratt & Whitney PW4000 or Rolls-Royce Trent 700", fact: "Shares its wing and cockpit with the four-engined A340, so pilots can fly both on one type rating.")
        t["A333"] = .init(name: "A330-300", maker: "Airbus", firstFlight: 1992, seats: "250–300", rangeKm: 11_750, cruise: "Mach 0.82", lengthM: 63.7, wingspanM: 60.3, mtowT: 242, engines: "2 × GE CF6-80E, Pratt & Whitney PW4000 or Rolls-Royce Trent 700", fact: "One of the most widely used widebodies on medium-haul routes, from Europe to Asia.")
        t["A339"] = .init(name: "A330-900neo", maker: "Airbus", firstFlight: 2017, seats: "260–300", rangeKm: 13_300, cruise: "Mach 0.82", lengthM: 63.7, wingspanM: 64.0, mtowT: 251, engines: "2 × Rolls-Royce Trent 7000", fact: "New engines and a longer wing with sharklets make it about 25% more fuel-efficient per seat than older A330s.")
        t["A359"] = .init(name: "A350-900", maker: "Airbus", firstFlight: 2013, seats: "300–350", rangeKm: 15_000, cruise: "Mach 0.85", lengthM: 66.8, wingspanM: 64.75, mtowT: 283, engines: "2 × Rolls-Royce Trent XWB", fact: "Over half its structure is carbon-fibre composite, and its wingtips flex upwards several metres in flight.")
        t["A35K"] = .init(name: "A350-1000", maker: "Airbus", firstFlight: 2016, seats: "350–410", rangeKm: 16_100, cruise: "Mach 0.85", lengthM: 73.8, wingspanM: 64.75, mtowT: 322, engines: "2 × Rolls-Royce Trent XWB-97", fact: "Has six-wheel main landing gear bogies to carry its extra weight, unlike the A350-900's four.")
        t["A388"] = .init(name: "A380-800", maker: "Airbus", firstFlight: 2005, seats: "500–850", rangeKm: 15_000, cruise: "Mach 0.85", lengthM: 72.7, wingspanM: 79.8, mtowT: 575, engines: "4 × Rolls-Royce Trent 900 or Engine Alliance GP7200", fact: "The largest passenger airliner ever built, with two full-length decks. Production ended in 2021.")
        // Boeing 737
        t["B737"] = .init(name: "737-700", maker: "Boeing", firstFlight: 1997, seats: "126–149", rangeKm: 6_370, cruise: "Mach 0.785", lengthM: 33.6, wingspanM: 35.8, mtowT: 70.1, engines: "2 × CFM56-7B", fact: "Southwest Airlines flew hundreds of them; it's also the basis of the Boeing Business Jet.")
        t["B738"] = .init(name: "737-800", maker: "Boeing", firstFlight: 1997, seats: "162–189", rangeKm: 5_400, cruise: "Mach 0.785", lengthM: 39.5, wingspanM: 35.8, mtowT: 79.0, engines: "2 × CFM56-7B", fact: "The most-produced 737 version: nearly 5,000 were built, and the 737 family is the best-selling jetliner ever.")
        t["B739"] = .init(name: "737-900ER", maker: "Boeing", firstFlight: 2006, seats: "178–220", rangeKm: 5_900, cruise: "Mach 0.785", lengthM: 42.1, wingspanM: 35.8, mtowT: 85.1, engines: "2 × CFM56-7B", fact: "Added extra emergency exits so it could carry up to 220 people.")
        t["B37M"] = .init(name: "737 MAX 7", maker: "Boeing", firstFlight: 2018, seats: "138–153", rangeKm: 7_130, cruise: "Mach 0.79", lengthM: 35.6, wingspanM: 35.9, mtowT: 80.3, engines: "2 × CFM LEAP-1B", fact: "The smallest MAX trades seats for range: it has the longest legs of the family.")
        t["B38M"] = .init(name: "737 MAX 8", maker: "Boeing", firstFlight: 2016, seats: "162–210", rangeKm: 6_570, cruise: "Mach 0.79", lengthM: 39.5, wingspanM: 35.9, mtowT: 82.2, engines: "2 × CFM LEAP-1B", fact: "Split-tip winglets and LEAP-1B engines with saw-toothed nacelles burn about 14% less fuel than the 737-800.")
        t["B39M"] = .init(name: "737 MAX 9", maker: "Boeing", firstFlight: 2017, seats: "178–220", rangeKm: 6_570, cruise: "Mach 0.79", lengthM: 42.2, wingspanM: 35.9, mtowT: 88.3, engines: "2 × CFM LEAP-1B", fact: "A stretched MAX 8; many have a deactivated mid-cabin exit door, sealed with a door plug.")
        // Boeing 757/767
        t["B752"] = .init(name: "757-200", maker: "Boeing", firstFlight: 1982, seats: "200–239", rangeKm: 7_250, cruise: "Mach 0.80", lengthM: 47.3, wingspanM: 38.1, mtowT: 115.7, engines: "2 × Rolls-Royce RB211-535 or Pratt & Whitney PW2000", fact: "Famously overpowered: it can take off from short runways and still cross the Atlantic.")
        t["B753"] = .init(name: "757-300", maker: "Boeing", firstFlight: 1998, seats: "243–280", rangeKm: 6_300, cruise: "Mach 0.80", lengthM: 54.4, wingspanM: 38.1, mtowT: 123.6, engines: "2 × Rolls-Royce RB211-535 or Pratt & Whitney PW2000", fact: "The longest single-aisle twinjet ever built; only 55 were made.")
        t["B763"] = .init(name: "767-300ER", maker: "Boeing", firstFlight: 1986, seats: "218–269", rangeKm: 11_070, cruise: "Mach 0.80", lengthM: 54.9, wingspanM: 47.6, mtowT: 186.9, engines: "2 × GE CF6-80C2 or Pratt & Whitney PW4000", fact: "Its 2-3-2 seating means only one middle seat per row in economy.")
        t["B764"] = .init(name: "767-400ER", maker: "Boeing", firstFlight: 1999, seats: "245–304", rangeKm: 10_400, cruise: "Mach 0.80", lengthM: 61.4, wingspanM: 51.9, mtowT: 204.1, engines: "2 × GE CF6-80C2", fact: "Has raked wingtips and a 777-style interior; only Delta and United bought the passenger version.")
        // Boeing 777/787/747
        t["B772"] = .init(name: "777-200ER", maker: "Boeing", firstFlight: 1994, seats: "301–368", rangeKm: 13_080, cruise: "Mach 0.84", lengthM: 63.7, wingspanM: 60.9, mtowT: 297.6, engines: "2 × GE90, Pratt & Whitney PW4000 or Rolls-Royce Trent 800", fact: "The first airliner designed entirely on computer, with no full-size mock-up.")
        t["B77L"] = .init(name: "777-200LR", maker: "Boeing", firstFlight: 2005, seats: "301–317", rangeKm: 15_840, cruise: "Mach 0.84", lengthM: 63.7, wingspanM: 64.8, mtowT: 347.5, engines: "2 × GE90-110B or -115B", fact: "Set a record in 2005 by flying 21,602 km nonstop from Hong Kong to London the long way round.")
        t["B77W"] = .init(name: "777-300ER", maker: "Boeing", firstFlight: 2003, seats: "350–396", rangeKm: 13_650, cruise: "Mach 0.84", lengthM: 73.9, wingspanM: 64.8, mtowT: 351.5, engines: "2 × GE90-115B", fact: "Its GE90-115B engines held the record for the most powerful jet engine in service, about 115,000 lbf each.")
        t["B788"] = .init(name: "787-8 Dreamliner", maker: "Boeing", firstFlight: 2009, seats: "242–248", rangeKm: 13_530, cruise: "Mach 0.85", lengthM: 56.7, wingspanM: 60.1, mtowT: 228, engines: "2 × GE GEnx-1B or Rolls-Royce Trent 1000", fact: "Mostly carbon-fibre, so the cabin can be kept at a lower altitude and higher humidity, with bigger dimmable windows.")
        t["B789"] = .init(name: "787-9 Dreamliner", maker: "Boeing", firstFlight: 2013, seats: "290–296", rangeKm: 14_010, cruise: "Mach 0.85", lengthM: 62.8, wingspanM: 60.1, mtowT: 254, engines: "2 × GE GEnx-1B or Rolls-Royce Trent 1000", fact: "Flies some of the world's longest routes, like Perth to London nonstop (about 17 hours).")
        t["B78X"] = .init(name: "787-10 Dreamliner", maker: "Boeing", firstFlight: 2017, seats: "330–336", rangeKm: 11_730, cruise: "Mach 0.85", lengthM: 68.3, wingspanM: 60.1, mtowT: 254, engines: "2 × GE GEnx-1B or Rolls-Royce Trent 1000", fact: "Built only in South Carolina, because it's too long to fit Boeing's Dreamlifter transport plane.")
        t["B744"] = .init(name: "747-400", maker: "Boeing", firstFlight: 1988, seats: "416–524", rangeKm: 13_490, cruise: "Mach 0.85", lengthM: 70.6, wingspanM: 64.4, mtowT: 396.9, engines: "4 × Pratt & Whitney PW4000, GE CF6-80C2 or Rolls-Royce RB211", fact: "The \"Queen of the Skies\"; winglets and a two-pilot glass cockpit set it apart from earlier 747s.")
        t["B748"] = .init(name: "747-8", maker: "Boeing", firstFlight: 2010, seats: "410–467", rangeKm: 14_320, cruise: "Mach 0.855", lengthM: 76.3, wingspanM: 68.4, mtowT: 447.7, engines: "4 × GE GEnx-2B", fact: "The longest passenger airliner until the 777-9; the last 747 was delivered in 2023.")
        // Embraer
        t["E170"] = .init(name: "E170", maker: "Embraer", firstFlight: 2002, seats: "66–78", rangeKm: 3_900, cruise: "Mach 0.78", lengthM: 29.9, wingspanM: 26.0, mtowT: 37.2, engines: "2 × GE CF34-8E", fact: "Every Embraer E-Jet has 2-2 seating, so there are no middle seats.")
        t["E75L"] = .init(name: "E175", maker: "Embraer", firstFlight: 2003, seats: "76–88", rangeKm: 4_000, cruise: "Mach 0.78", lengthM: 31.7, wingspanM: 28.7, mtowT: 40.4, engines: "2 × GE CF34-8E", fact: "The backbone of US regional flying, sized to fit pilot-contract limits of 76 seats and 86,000 lb.")
        t["E75S"] = t["E75L"]
        t["E190"] = .init(name: "E190", maker: "Embraer", firstFlight: 2004, seats: "96–114", rangeKm: 4_500, cruise: "Mach 0.78", lengthM: 36.2, wingspanM: 28.7, mtowT: 51.8, engines: "2 × GE CF34-10E", fact: "Its 'double-bubble' fuselage gives a roomier cabin than most planes its size.")
        t["E195"] = .init(name: "E195", maker: "Embraer", firstFlight: 2004, seats: "100–124", rangeKm: 4_260, cruise: "Mach 0.78", lengthM: 38.7, wingspanM: 28.7, mtowT: 52.3, engines: "2 × GE CF34-10E", fact: "The largest first-generation E-Jet, popular with European airlines.")
        t["E290"] = .init(name: "E190-E2", maker: "Embraer", firstFlight: 2016, seats: "97–114", rangeKm: 5_300, cruise: "Mach 0.78", lengthM: 36.2, wingspanM: 33.7, mtowT: 56.4, engines: "2 × Pratt & Whitney PW1900G geared turbofans", fact: "Among the quietest jets in its class, with a new longer wing and fly-by-wire controls.")
        t["E295"] = .init(name: "E195-E2", maker: "Embraer", firstFlight: 2017, seats: "120–146", rangeKm: 4_800, cruise: "Mach 0.78", lengthM: 41.5, wingspanM: 35.1, mtowT: 62.5, engines: "2 × Pratt & Whitney PW1900G geared turbofans", fact: "Nicknamed the \"Profit Hunter\": early test aircraft wore shark, tiger and eagle faces on their noses.")
        // Bombardier / De Havilland / ATR
        t["CRJ2"] = .init(name: "CRJ200", maker: "Bombardier", firstFlight: 1991, seats: "50", rangeKm: 3_000, cruise: "Mach 0.74", lengthM: 26.8, wingspanM: 21.2, mtowT: 24.0, engines: "2 × GE CF34-3B1", fact: "Developed from the Challenger business jet; it helped launch the regional-jet boom of the 1990s.")
        t["CRJ7"] = .init(name: "CRJ700", maker: "Bombardier", firstFlight: 1999, seats: "66–78", rangeKm: 2_650, cruise: "Mach 0.78", lengthM: 32.5, wingspanM: 23.2, mtowT: 34.0, engines: "2 × GE CF34-8C", fact: "A stretched CRJ with a lowered cabin floor so passengers can stand up straighter.")
        t["CRJ9"] = .init(name: "CRJ900", maker: "Bombardier", firstFlight: 2001, seats: "76–90", rangeKm: 2_950, cruise: "Mach 0.78", lengthM: 36.2, wingspanM: 24.9, mtowT: 38.3, engines: "2 × GE CF34-8C5", fact: "The CRJ line was sold to Mitsubishi in 2020, and production ended that year.")
        t["CRJX"] = .init(name: "CRJ1000", maker: "Bombardier", firstFlight: 2009, seats: "97–104", rangeKm: 3_000, cruise: "Mach 0.78", lengthM: 39.1, wingspanM: 26.2, mtowT: 41.6, engines: "2 × GE CF34-8C5A1", fact: "The longest CRJ; flown mostly by European and Asian regional airlines.")
        t["DH8D"] = .init(name: "Dash 8-400", maker: "De Havilland Canada", firstFlight: 1998, seats: "68–90", rangeKm: 2_040, cruise: "360 kt", lengthM: 32.8, wingspanM: 28.4, mtowT: 29.3, engines: "2 × Pratt & Whitney Canada PW150A turboprops", fact: "One of the fastest turboprop airliners, nearly as quick as a jet on short hops.")
        t["AT72"] = .init(name: "ATR 72", maker: "ATR", firstFlight: 1988, seats: "68–78", rangeKm: 1_500, cruise: "275 kt", lengthM: 27.2, wingspanM: 27.1, mtowT: 23.0, engines: "2 × Pratt & Whitney Canada PW127 turboprops", fact: "Passengers board through a door at the back; the front holds the cargo hold.")
        t["AT76"] = .init(name: "ATR 72-600", maker: "ATR", firstFlight: 2009, seats: "68–78", rangeKm: 1_500, cruise: "275 kt", lengthM: 27.2, wingspanM: 27.1, mtowT: 23.0, engines: "2 × Pratt & Whitney Canada PW127M turboprops", fact: "Burns about 40% less fuel per seat than a regional jet on short routes.")
        t["AT75"] = t["AT76"]
        // Others
        t["B712"] = .init(name: "717-200", maker: "Boeing", firstFlight: 1998, seats: "106–134", rangeKm: 3_800, cruise: "Mach 0.77", lengthM: 37.8, wingspanM: 28.5, mtowT: 54.9, engines: "2 × Rolls-Royce BR715", fact: "Began life as the McDonnell Douglas MD-95, descended from the 1960s DC-9.")
        t["MD11"] = .init(name: "MD-11", maker: "McDonnell Douglas", firstFlight: 1990, seats: "285–410", rangeKm: 12_600, cruise: "Mach 0.83", lengthM: 61.6, wingspanM: 51.7, mtowT: 286, engines: "3 × GE CF6-80C2 or Pratt & Whitney PW4000 (one in the tail)", fact: "Now flies almost only as a freighter, for FedEx and UPS among others.")
        return t
    }()
    // swiftlint:enable line_length
}
