import Foundation

/// Finite ESPN scoreboard routes verified by the Kyro donor on 2026-11-10.
/// Do not synthesize a route from a display name or accept an unknown key.
struct SportsSoccerCompetition: Identifiable, Sendable {
    let key: String
    let name: String
    let region: String
    var id: String { key }
}

enum SportsSoccerRegistry {
    static let verified: [SportsSoccerCompetition] = [
        .init(key: "eng.1", name: "English Premier League", region: "England"),
        .init(key: "esp.1", name: "La Liga", region: "Spain"),
        .init(key: "ger.1", name: "Bundesliga", region: "Germany"),
        .init(key: "ita.1", name: "Serie A", region: "Italy"),
        .init(key: "fra.1", name: "Ligue 1", region: "France"),
        .init(key: "ned.1", name: "Eredivisie", region: "Netherlands"),
        .init(key: "por.1", name: "Primeira Liga", region: "Portugal"),
        .init(key: "sco.1", name: "Scottish Premiership", region: "Scotland"),
        .init(key: "bel.1", name: "Belgian Pro League", region: "Belgium"),
        .init(key: "tur.1", name: "Süper Lig", region: "Türkiye"),
        .init(key: "aut.1", name: "Austrian Bundesliga", region: "Austria"),
        .init(key: "gre.1", name: "Super League", region: "Greece"),
        .init(key: "usa.1", name: "Major League Soccer", region: "United States / Canada"),
        .init(key: "mex.1", name: "Liga MX", region: "Mexico"),
        .init(key: "bra.1", name: "Brasileirão Série A", region: "Brazil"),
        .init(key: "bra.2", name: "Brasileirão Série B", region: "Brazil"),
        .init(key: "arg.1", name: "Liga Profesional", region: "Argentina"),
        .init(key: "col.1", name: "Primera A", region: "Colombia"),
        .init(key: "chi.1", name: "Primera División", region: "Chile"),
        .init(key: "uru.1", name: "Primera División", region: "Uruguay"),
        .init(key: "jpn.1", name: "J1 League", region: "Japan"),
        .init(key: "aus.1", name: "A-League Men", region: "Australia"),
        .init(key: "chn.1", name: "Chinese Super League", region: "China"),
        .init(key: "ind.1", name: "Indian Super League", region: "India"),
        .init(key: "uefa.champions", name: "UEFA Champions League", region: "Europe"),
        .init(key: "uefa.europa", name: "UEFA Europa League", region: "Europe"),
        .init(key: "uefa.europa.conf", name: "UEFA Conference League", region: "Europe"),
        .init(key: "uefa.super_cup", name: "UEFA Super Cup", region: "Europe"),
        .init(key: "conmebol.libertadores", name: "Copa Libertadores", region: "South America"),
        .init(key: "conmebol.sudamericana", name: "Copa Sudamericana", region: "South America"),
        .init(key: "concacaf.champions_cup", name: "CONCACAF Champions Cup", region: "North and Central America"),
        .init(key: "afc.champions", name: "AFC Champions League", region: "Asia"),
        .init(key: "caf.champions", name: "CAF Champions League", region: "Africa"),
        .init(key: "fifa.cwc", name: "FIFA Club World Cup", region: "World"),
        .init(key: "uefa.euro", name: "UEFA European Championship", region: "Europe"),
        .init(key: "conmebol.america", name: "Copa América", region: "South America"),
        .init(key: "concacaf.gold", name: "CONCACAF Gold Cup", region: "North and Central America"),
        .init(key: "caf.nations", name: "Africa Cup of Nations", region: "Africa"),
        .init(key: "afc.asian.cup", name: "AFC Asian Cup", region: "Asia"),
        .init(key: "usa.nwsl", name: "NWSL", region: "United States"),
        .init(key: "eng.w.1", name: "Women’s Super League", region: "England"),
        .init(key: "esp.w.1", name: "Liga F", region: "Spain"),
        .init(key: "fra.w.1", name: "Division 1 Féminine", region: "France"),
        .init(key: "fifa.wwc", name: "FIFA Women’s World Cup", region: "World"),
        .init(key: "uefa.weuro", name: "UEFA Women’s Euro", region: "Europe")
    ]
}
