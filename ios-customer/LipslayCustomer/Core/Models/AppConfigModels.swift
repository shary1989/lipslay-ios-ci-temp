import Foundation

/// Remote feature/button configuration (parity with `data/AppConfig.kt`).
/// Parsed from the `/home` or app-config payload so the backend can toggle
/// sections/buttons without a client release.

struct FeatureState {
    let isActive: Bool
    init(_ active: Bool = true) { isActive = active }
}

struct AppFeatures {
    var hamsafar = FeatureState(true)
    var expert = FeatureState(true)
    var agency = FeatureState(true)
    var market = FeatureState(true)
    var shop = FeatureState(true)
}

struct AppButtons {
    var joinExpert = true
    var joinHamsafar = true
    var joinCustomer = true
    var joinAgency = true
    var joinAffiliate = true
    var joinMarket = true
    var loginGoogle = true
}

struct AppConfigModel {
    var features = AppFeatures()
    var buttons = AppButtons()
    var sections: [String: Bool] = [:]
    var showHomeQualityBadges: Bool = false
    var showHomeOurPromise: Bool = false

    func isSectionActive(_ key: String, default defaultValue: Bool = true) -> Bool {
        sections[key] ?? defaultValue
    }

    static func from(_ json: LipslayJSON) -> AppConfigModel {
        var cfg = AppConfigModel()

        let feats = json.json("features")
        cfg.features.hamsafar = FeatureState(feats.json("hamsafar").bool("is_active", default: true))
        cfg.features.expert = FeatureState(feats.json("expert").bool("is_active", default: true))
        cfg.features.agency = FeatureState(feats.json("agency").bool("is_active", default: true))
        cfg.features.market = FeatureState(feats.json("market").bool("is_active", default: true))
        cfg.features.shop = FeatureState(feats.json("shop").bool("is_active", default: true))

        let btns = json.json("buttons")
        let ui = json.json("ui_settings")
        cfg.buttons.joinExpert = btns.json("join_expert").bool("is_active", default: ui.bool("btn_join_expert", default: true))
        cfg.buttons.joinHamsafar = btns.json("join_hamsafar").bool("is_active", default: ui.bool("btn_join_hamsafar", default: true))
        cfg.buttons.joinCustomer = btns.json("join_customer").bool("is_active", default: ui.bool("btn_join_customer", default: true))
        cfg.buttons.joinAgency = btns.json("join_agency").bool("is_active", default: ui.bool("btn_join_agency", default: true))
        cfg.buttons.joinAffiliate = btns.json("join_affiliate").bool("is_active", default: ui.bool("btn_join_affiliate", default: true))
        cfg.buttons.joinMarket = btns.json("join_market").bool("is_active", default: ui.bool("btn_join_market", default: true))
        cfg.buttons.loginGoogle = btns.json("login_google").bool("is_active", default: ui.bool("btn_login_google", default: true))

        if let sec = json.json("sections").object {
            for (k, v) in sec {
                cfg.sections[k] = (v as? Bool) ?? (v as? NSNumber)?.boolValue ?? true
            }
        } else {
            for item in json.jsonArray("homepage_sections") {
                let k = item.string("key")
                if !k.isEmpty { cfg.sections[k] = true }
            }
        }

        cfg.showHomeQualityBadges = json.bool("show_home_quality_badges", default: ui.bool("show_home_quality_badges", default: cfg.sections["trust_bar"] ?? false))
        cfg.showHomeOurPromise = json.bool("show_home_our_promise", default: ui.bool("show_home_our_promise", default: cfg.sections["lipslay_promise"] ?? false))

        return cfg
    }
}
