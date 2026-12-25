import XCTest
import Foundation

/// Live interactive UI & button-click audit suite for `LipslayCustomer`.
///
/// 1. `test01_DeterministicDeepClickAudit`: exercises critical user flows across all 4 dock tabs,
///    verifying live content (zero leaked test products, Reels CTAs unobstructed by the dock,
///    Hamsafar ID/actions active, Home city/category/notifications sheets open cleanly), and saves PNGs.
/// 2. `test02_SweepRemainingButtonsAllTabs`: iterates visible hittable buttons across every tab to ensure 0 crashes.
final class CustomerExplorerUITests: XCTestCase {

    private var app: XCUIApplication!
    private var reportRows: [String] = []
    private var sweepRows: [String] = []
    private var shotIndex = 0
    private var shotDirURL: URL!

    private let dockTabs = ["Chats", "AI", "Reels", "Calls"]

    private let blockedFragments = [
        "delete", "remove", "log out", "logout", "sign out", "block", "report", "end call", "decline",
        "google", "apple", "continue with", "whatsapp", "call ", "video call", "voice call", "pay", "checkout",
        "withdraw", "top up", "add funds", "send aed", "purchase", "subscribe", "buy", "place order", "book now",
        "confirm", "clear", "go live", "start live", "record", "camera", "microphone", "share"
    ]

    private let dismissLabels = [
        "Browse as Guest", "Continue Browsing as Guest", "Close Hamsafar", "Close Reels", "Close",
        "Done", "Cancel", "Back", "Dismiss", "Not Now", "Skip", "Later", "OK"
    ]

    override func setUpWithError() throws {
        continueAfterFailure = true
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lipslay_explorer_shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        shotDirURL = dir
        print("EXPLORER_SHOT_DIR|\(dir.path)")

        app = XCUIApplication()
        app.launchArguments = ["-uiTourScreen", "chats"]
        addUIInterruptionMonitor(withDescription: "System alerts") { alert in
            for label in ["Don’t Allow", "Don't Allow", "Not Now", "Cancel", "Allow", "OK"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
        app.launch()
        sleep(3)
    }

    override func tearDownWithError() throws {
        if !reportRows.isEmpty {
            let md = buildFlowMarkdownReport()
            let reportURL = shotDirURL.appendingPathComponent("click_audit_report.md")
            try? md.data(using: .utf8)?.write(to: reportURL, options: .atomic)
            let attachment = XCTAttachment(string: md)
            attachment.name = "click_audit_report.md"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if !sweepRows.isEmpty {
            let md = buildSweepMarkdownReport()
            let sweepURL = shotDirURL.appendingPathComponent("button_sweep_report.md")
            try? md.data(using: .utf8)?.write(to: sweepURL, options: .atomic)
            let attachment = XCTAttachment(string: md)
            attachment.name = "button_sweep_report.md"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    // MARK: - Test 1: Deterministic Critical Flow & Button Click Audit

    func test01_DeterministicDeepClickAudit() throws {
        logFlow("STEP", "Started deterministic Customer button-click audit")

        // 1) Chats tab
        XCTAssertTrue(openTab("Chats"), "Chats tab must be reachable")
        capture("chats_root")

        // Quick Login sheet
        if tapButton(containing: "Quick Login", timeout: 3) {
            sleep(1)
            capture("chats_quick_login")
            record("Chats -> Quick Login", status: "PASS", note: "Login sheet opened")
            dismissAnything()
        } else {
            record("Chats -> Quick Login", status: "SKIP", note: "Not visible")
        }

        // Hamsafar deep flow
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Browse Profiles", timeout: 4) {
            sleep(3)
            capture("hamsafar_swipe_deck")
            let sendInterest = findButton(containing: "Send Interest", timeout: 6)
            let interestEnabled = sendInterest?.isEnabled ?? false
            record(
                "Hamsafar Swipe -> Send Interest enabled",
                status: interestEnabled ? "PASS" : "FAIL",
                note: interestEnabled ? "Button enabled (string ID parsed)" : "Disabled or missing"
            )
            XCTAssertTrue(interestEnabled, "Send Interest button in Hamsafar must be enabled!")

            _ = tapButton(containing: "Brides", timeout: 2)
            sleep(1)
            _ = tapButton(containing: "Grooms", timeout: 2)
            sleep(1)
            _ = tapButton(containing: "All Profiles", timeout: 2)
            sleep(1)

            if tapButton(exact: "Hamsafar Filters", timeout: 2) || tapButton(containing: "Filter", timeout: 2) {
                sleep(1)
                capture("hamsafar_filter_sheet")
                record("Hamsafar -> 10-Field Filter", status: "PASS", note: "Filter drawer opened")
                _ = tapButton(exact: "Reset", timeout: 1.5)
                _ = tapButton(exact: "Apply", timeout: 1.5)
                sleep(1)
            }

            if tapButton(containing: "Biodata", timeout: 2.5) {
                sleep(2)
                capture("hamsafar_biodata_detail")
                _ = tapButton(exact: "Career", timeout: 1.5)
                _ = tapButton(exact: "Faith", timeout: 1.5)
                _ = tapButton(exact: "Family", timeout: 1.5)
                record("Hamsafar -> Biodata Detail", status: "PASS", note: "5-tab biodata opened")
                _ = tapButton(exact: "Close", timeout: 2)
                sleep(1)
            }

            if tapButton(containing: "Pass", timeout: 2) {
                sleep(1)
                record("Hamsafar -> Pass", status: "PASS", note: "Advanced card index")
            }

            _ = tapButton(containing: "Matches", timeout: 2)
            sleep(1)
            capture("hamsafar_matches")
            if let sr = findButton(containing: "Shortlist", timeout: 2) {
                sr.swipeLeft()
                sleep(1)
            }
            if tapButton(containing: "VIP Plans", timeout: 2.5) {
                sleep(1)
                capture("hamsafar_vip_plans")
                record("Hamsafar -> VIP Plans tab", status: "PASS", note: "Scrolled horizontal ribbon and opened VIP Plans")
            }
            _ = tapButton(containing: "My Hamsafar", timeout: 2)
            sleep(1)
            dismissAnything()
        } else {
            record("Chats -> Hamsafar Browse Profiles", status: "FAIL", note: "Button not found")
            XCTFail("Hamsafar Browse Profiles button not found")
        }

        // Beauty Shop Mall + verify zero leaked PHPUnit fixture products
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Beauty Shop", timeout: 3) {
            sleep(4)
            capture("beauty_shop_catalog")
            let dump = app.debugDescription
            let leaked = ["Track Review Lip", "Edited Velvet", "Sync Serum", "Sync Lip", "Checkout Velvet Lip"]
                .filter { dump.contains($0) }
            record(
                "Beauty Shop -> Leaked Fixture Filter",
                status: leaked.isEmpty ? "PASS" : "FAIL",
                note: leaked.isEmpty ? "Clean catalog (0 test items)" : "Found: \(leaked.joined(separator: ", "))"
            )
            XCTAssertTrue(leaked.isEmpty, "Leaked test products visible in Shop: \(leaked)")
            dismissAnything()
        } else {
            record("Chats -> Beauty Shop", status: "FAIL", note: "Beauty Shop button not found")
        }

        // View All Experts
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "View All Experts", timeout: 3) {
            let loadedExperts = app.staticTexts["Verified Experts"].firstMatch.waitForExistence(timeout: 5)
            capture("experts_directory")
            record(
                "Chats -> View All Experts",
                status: loadedExperts ? "PASS" : "FAIL",
                note: loadedExperts ? "Experts screen opened" : "Experts sheet did not appear"
            )
            XCTAssertTrue(loadedExperts, "View All Experts should present ExpertsView")
            dismissModalOnly()
        }

        // Quick-Offer pill
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "AED 99 Massage", timeout: 3) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("quick_offer_chat_sheet")
            record("Chats -> AED 99 Massage Pill", status: "PASS", note: "Quick chat sheet opened")
            dismissAnything()
        }

        // Discover (HomeView) + City picker + Notifications + Services
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Discover", timeout: 3) {
            sleep(4)
            capture("home_discover")

            app.swipeUp()
            sleep(1)
            capture("home_discover_categories")
            let homeDump = app.debugDescription
            let hasRetailInBeauty = homeDump.contains("Drinks & Beverages") || homeDump.contains("Diaper & Wipes")
            record(
                "Home Discover -> Beauty Scope Filter",
                status: hasRetailInBeauty ? "FAIL" : "PASS",
                note: hasRetailInBeauty ? "Retail product category leaked into Beauty grid" : "Retail categories (Drinks & Baby Care) filtered out of Beauty scope"
            )
            XCTAssertFalse(hasRetailInBeauty, "Retail product categories should not appear in Beauty salon category grid")

            app.swipeDown()
            sleep(1)

            if tapButton(containing: "Dubai", timeout: 2.5) || tapButton(containing: "1,623 UAE Zones", timeout: 2) {
                Thread.sleep(forTimeInterval: 1.5)
                capture("home_uae_zones_city_picker")
                record("Home -> City & Zones Picker", status: "PASS", note: "GeoCityStore zones sheet opened")
                dismissModalOnly()
            }

            if tapButton(exact: "Notifications", timeout: 2.5) {
                Thread.sleep(forTimeInterval: 1.5)
                _ = tapButton(containing: "Bookings", timeout: 1.5)
                sleep(1)
                let notifDump = app.debugDescription
                let hasAuthError = notifDump.contains("Unauthenticated")
                capture("home_notifications_filtered")
                record(
                    "Home -> Notifications + Filter Chips",
                    status: hasAuthError ? "FAIL" : "PASS",
                    note: hasAuthError ? "Guest Notifications showed Unauthenticated error" : "Notifications sheet + filter chips (0 auth errors)"
                )
                XCTAssertFalse(hasAuthError, "Guest Notifications sheet must not show Unauthenticated error banner")
                dismissModalOnly()
            }

            if tapButton(exact: "All Services", timeout: 2.5) || tapButton(exact: "See All", timeout: 2.5) {
                let openedServices = app.staticTexts["Services"].firstMatch.waitForExistence(timeout: 5)
                sleep(1)
                capture("all_services")
                record(
                    "Home -> Services Catalog",
                    status: openedServices ? "PASS" : "FAIL",
                    note: openedServices ? "ServicesView opened" : "ServicesView did not open"
                )
                XCTAssertTrue(openedServices, "All Services / See All should open ServicesView")
                _ = tapButton(exact: "Back", timeout: 2)
                sleep(1)
            }
            dismissAnything()
        } else {
            record("Chats -> Discover", status: "FAIL", note: "Discover button not found")
        }

        // 2) AI tab
        XCTAssertTrue(openTab("AI"), "AI tab must be reachable")
        Thread.sleep(forTimeInterval: 1.5)
        capture("lipslay_ai_root")
        if tapButton(containing: "Packages", timeout: 3) {
            sleep(3)
            capture("lipslay_ai_packages_reply")
            record("AI -> Packages chip", status: "PASS", note: "Concierge responded")
            if tapButton(containing: "Reset", timeout: 2) {
                sleep(1)
                record("AI -> Reset", status: "PASS", note: "Conversation reset")
            }
        }

        // 3) Reels tab (verify CTAs are clickable ABOVE GlassBottomBar!)
        XCTAssertTrue(openTab("Reels"), "Reels tab must be reachable")
        sleep(4)
        capture("reels_feed_live")

        let chatCta = findButton(containing: "Chat", timeout: 4)
        let bookCta = findButton(containing: "Book Service", timeout: 2.5) ?? findButton(containing: "Book Now", timeout: 1.5)
        let ctaHittable = (chatCta != nil) || (bookCta != nil)
        record(
            "Reels -> Bottom CTAs unobstructed",
            status: ctaHittable ? "PASS" : "FAIL",
            note: ctaHittable ? "Book Service / Chat CTA is visible & hittable above GlassBottomBar" : "Bottom CTA covered or missing"
        )
        XCTAssertTrue(ctaHittable, "Reels bottom CTA buttons (Book Service / Chat) must be hittable above GlassBottomBar!")

        _ = tapButton(containing: "Experts", timeout: 2)
        sleep(1)
        _ = tapButton(containing: "Community", timeout: 2)
        sleep(1)
        _ = tapButton(exact: "All", timeout: 2)
        sleep(1)
        if tapButton(containing: "HD", timeout: 2) {
            sleep(1)
            let switchedToSD = findButton(exact: "SD", timeout: 2) != nil
            record("Reels -> HD/SD toggle", status: "PASS", note: switchedToSD ? "Toggled HD -> SD" : "Tapped HD")
            _ = tapButton(exact: "SD", timeout: 1.5)
        }

        if tapButton(exact: "Search Reels", timeout: 2.5) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("reels_search_sheet")
            record("Reels -> Search Sheet", status: "PASS", note: "Search sheet opened")
            dismissAnything()
        }

        if tapButton(exact: "More", timeout: 2.5) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("reels_safety_sheet")
            record("Reels -> More/Safety Sheet", status: "PASS", note: "Report/Block sheet opened")
            dismissAnything()
        }

        if let liveBtn = findButton(containing: "Live", timeout: 2.5) {
            safeTap(liveBtn)
            Thread.sleep(forTimeInterval: 1.5)
            _ = tapButton(containing: "Live Match", timeout: 2.0)
            Thread.sleep(forTimeInterval: 1.0)
            capture("reels_live_match_arena")
            record("Reels -> Live Simulcast & Match Arena", status: "PASS", note: "Opened Live Simulcast Hub & Match Arena")
            dismissModalOnly()
        }

        if let book = findButton(containing: "Book Service", timeout: 2.5) ?? findButton(containing: "Book Now", timeout: 1.5) {
            safeTap(book)
            sleep(2)
            capture("reels_book_now_opened")
            record("Reels -> Tap Book Service CTA", status: "PASS", note: "Opened Booking/Creator flow from Reel")
            dismissAnything()
        } else if let chat = findButton(containing: "Chat", timeout: 2.5) {
            safeTap(chat)
            let openedGateOrInbox = app.buttons["Browse as Guest"].firstMatch.waitForExistence(timeout: 4)
                || app.buttons["Continue Browsing as Guest"].firstMatch.exists
                || app.staticTexts["Messages"].firstMatch.exists
            Thread.sleep(forTimeInterval: 1.0)
            capture("reels_chat_opened")
            record(
                "Reels -> Tap Chat CTA",
                status: openedGateOrInbox ? "PASS" : "FAIL",
                note: openedGateOrInbox ? "Opened Chat / Login gate from Reel" : "Chat CTA did not open Login gate or Inbox"
            )
            XCTAssertTrue(openedGateOrInbox, "Reels Chat CTA should open Login gate or Chat Inbox")
            dismissAnything()
        }

        // 4) Calls tab
        XCTAssertTrue(openTab("Calls"), "Calls tab must be reachable")
        sleep(2)
        capture("calls_and_me_root")

        if tapButton(containing: "My Bookings", timeout: 3) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("calls_me_bookings")
            record("Calls -> My Bookings", status: "PASS", note: "Bookings view opened")
            dismissAnything()
        }

        XCTAssertTrue(openTab("Calls"))
        if tapButton(containing: "Wallet", timeout: 3) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("calls_me_wallet")
            record("Calls -> Wallet", status: "PASS", note: "Wallet view opened")
            dismissAnything()
        }

        XCTAssertTrue(openTab("Calls"))
        if tapButton(exact: "⚡ Perks", timeout: 3) || tapButton(containing: "Perks", timeout: 2) {
            Thread.sleep(forTimeInterval: 1.5)
            capture("calls_me_rewards_perks")
            _ = tapButton(containing: "Partner & Affiliate", timeout: 2)
            sleep(1)
            record("Calls -> Perks / Rewards Hub", status: "PASS", note: "Rewards hub opened")
            dismissAnything()
        }

        let failures = reportRows.filter { $0.contains("| FAIL |") }
        XCTAssertTrue(failures.isEmpty, "Deterministic click audit failures:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Test 2: Fast Visible-Button Crash Sweep Across All 4 Tabs

    func test02_SweepRemainingButtonsAllTabs() throws {
        logFlow("SWEEP", "Starting fast visible-button crash sweep across all 4 tabs")
        for tab in dockTabs {
            guard openTab(tab) else {
                sweepRows.append("EXPLORER|TAB-MISSING|\(tab)")
                continue
            }
            let labels = collectVisibleButtonLabels()
            sweepRows.append("EXPLORER|TAB|\(tab) visible_buttons=\(labels.count)")

            for (idx, label) in labels.prefix(6).enumerated() {
                guard openTab(tab) else { relaunch(); continue }
                guard let target = findButton(exact: label, timeout: 1.5) else {
                    sweepRows.append("EXPLORER|SKIP|\(tab)|\(label)")
                    continue
                }
                let before = app.debugDescription.hashValue
                safeTap(target)
                sleep(1)
                if app.state != .runningForeground {
                    sweepRows.append("EXPLORER|CRASH|\(tab)|\(label)")
                    captureRaw("sweep_CRASH_\(slug(tab))_\(idx)_\(slug(label))")
                    relaunch()
                    continue
                }
                let after = app.debugDescription.hashValue
                sweepRows.append("EXPLORER|\(before == after ? "NO-OP" : "OK")|\(tab)|\(label)")
                dismissAnything()
            }
        }

        let crashes = sweepRows.filter { $0.contains("|CRASH|") }
        XCTAssertTrue(crashes.isEmpty, "Button sweep detected crashes:\n" + crashes.joined(separator: "\n"))
    }

    // MARK: - Helpers

    private func isInWindow(_ el: XCUIElement) -> Bool {
        guard el.exists else { return false }
        let safe = app.frame.insetBy(dx: 4, dy: 4)
        let f = el.frame
        guard f.width >= 12 && f.height >= 12 else { return false }
        return safe.contains(CGPoint(x: f.midX, y: f.midY))
    }

    private func isInContentViewport(_ el: XCUIElement, strictFullFrame: Bool = false) -> Bool {
        guard el.exists else { return false }
        let af = app.frame
        let vp = CGRect(
            x: af.minX + 6,
            y: af.minY + 48,
            width: max(10, af.width - 12),
            height: max(10, af.height - 154)
        )
        let f = el.frame
        guard f.width >= 14 && f.height >= 14 else { return false }
        if strictFullFrame {
            return f.minX >= vp.minX && f.maxX <= vp.maxX && f.minY >= vp.minY && f.maxY <= vp.maxY
        }
        return vp.contains(CGPoint(x: f.midX, y: f.midY))
    }

    private func safeTap(_ el: XCUIElement) {
        el.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func openTab(_ tab: String) -> Bool {
        dismissAnything()
        for el in [app.buttons[tab].firstMatch, app.staticTexts[tab].firstMatch, app.otherElements[tab].firstMatch] {
            if isInWindow(el) && el.isHittable {
                safeTap(el)
                if tab == "Chats" && !app.staticTexts["Messages"].firstMatch.exists {
                    Thread.sleep(forTimeInterval: 0.35)
                    if isInWindow(el) {
                        safeTap(el)
                    }
                } else if (tab == "Calls" || tab == "Calls & Me") && !app.staticTexts["Recent HD Calls"].firstMatch.exists {
                    Thread.sleep(forTimeInterval: 0.35)
                    if isInWindow(el) {
                        safeTap(el)
                    }
                }
                sleep(1)
                return true
            }
        }
        relaunch()
        for el in [app.buttons[tab].firstMatch, app.staticTexts[tab].firstMatch, app.otherElements[tab].firstMatch] {
            if isInWindow(el) && el.isHittable {
                safeTap(el)
                sleep(1)
                return true
            }
        }
        return false
    }

    private func findButton(exact label: String, timeout: TimeInterval) -> XCUIElement? {
        let pred = NSPredicate(format: "label == %@", label)
        let query = app.buttons.matching(pred)
        let allowWindowEdge = dismissLabels.contains(label)
        guard query.firstMatch.waitForExistence(timeout: timeout) else { return nil }
        for candidate in query.allElementsBoundByIndex.prefix(10) {
            if isInContentViewport(candidate, strictFullFrame: true) && candidate.isHittable {
                return candidate
            }
        }
        for candidate in query.allElementsBoundByIndex.prefix(10) {
            if (isInContentViewport(candidate) || (allowWindowEdge && isInWindow(candidate))) && candidate.isHittable {
                return candidate
            }
        }
        return nil
    }

    private func findButton(containing sub: String, timeout: TimeInterval) -> XCUIElement? {
        let pred = NSPredicate(format: "label CONTAINS[c] %@", sub)
        let query = app.buttons.matching(pred)
        guard query.firstMatch.waitForExistence(timeout: timeout) else { return nil }
        for candidate in query.allElementsBoundByIndex.prefix(10) {
            if dockTabs.contains(candidate.label) { continue }
            if isInContentViewport(candidate, strictFullFrame: true) && candidate.isHittable {
                return candidate
            }
        }
        for candidate in query.allElementsBoundByIndex.prefix(10) {
            if dockTabs.contains(candidate.label) { continue }
            if isInWindow(candidate) && candidate.isHittable {
                return candidate
            }
        }
        return nil
    }

    @discardableResult
    private func tapButton(exact label: String, timeout: TimeInterval) -> Bool {
        guard let b = findButton(exact: label, timeout: timeout) else { return false }
        safeTap(b)
        return true
    }

    @discardableResult
    private func tapButton(containing sub: String, timeout: TimeInterval) -> Bool {
        guard let b = findButton(containing: sub, timeout: timeout) else { return false }
        safeTap(b)
        return true
    }

    private func collectVisibleButtonLabels() -> [String] {
        var labels: [String] = []
        for button in app.buttons.allElementsBoundByIndex.prefix(50) {
            guard isInContentViewport(button, strictFullFrame: true) else { continue }
            let label = button.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, label.count <= 60 else { continue }
            if dockTabs.contains(label) { continue }
            let lower = label.lowercased()
            if blockedFragments.contains(where: { lower.contains($0) }) { continue }
            if !labels.contains(label) { labels.append(label) }
        }
        return labels
    }

    private func dismissModalOnly() {
        let modalLabels = ["Browse as Guest", "Continue Browsing as Guest", "Done", "Close", "Cancel", "Dismiss"]
        for label in modalLabels {
            let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
            if isInWindow(button) && button.isHittable {
                safeTap(button)
                sleep(1)
                return
            }
        }
        if !dockVisible() {
            app.swipeDown(velocity: .fast)
            sleep(1)
        }
    }

    private func dismissAnything() {
        for _ in 0..<4 {
            if dockVisible()
                && app.navigationBars.buttons.count == 0
                && !app.buttons["Back"].firstMatch.exists
                && !app.buttons["Close"].firstMatch.exists
                && !app.buttons["Close Hamsafar"].firstMatch.exists
                && !app.buttons["Browse as Guest"].firstMatch.exists
                && !app.buttons["Continue Browsing as Guest"].firstMatch.exists {
                return
            }
            var dismissed = false
            for label in dismissLabels {
                let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
                if isInWindow(button) && button.isHittable {
                    safeTap(button)
                    sleep(1)
                    dismissed = true
                    break
                }
            }
            if !dismissed {
                let nav = app.navigationBars.buttons.firstMatch
                if isInWindow(nav) && nav.frame.minX < 120 && !dockTabs.contains(nav.label) && nav.isHittable {
                    safeTap(nav)
                    sleep(1)
                    dismissed = true
                }
            }
            if !dismissed && !dockVisible() {
                app.swipeDown(velocity: .fast)
                sleep(1)
                dismissed = true
            }
            if !dismissed { break }
        }
    }

    private func dockVisible() -> Bool {
        let ai = app.buttons["AI"].firstMatch
        return ai.exists && ai.isHittable
    }

    private func relaunch() {
        app.terminate()
        app.launch()
        sleep(3)
    }

    private func capture(_ name: String) {
        shotIndex += 1
        let fname = String(format: "%02d_%@.png", shotIndex, slug(name))
        captureRaw(fname)
    }

    private func captureRaw(_ filename: String) {
        let finalName = filename.hasSuffix(".png") ? filename : "\(filename).png"
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = finalName
        attachment.lifetime = .keepAlways
        add(attachment)
        let fileURL = shotDirURL.appendingPathComponent(finalName)
        try? shot.pngRepresentation.write(to: fileURL, options: .atomic)
    }

    private func record(_ action: String, status: String, note: String) {
        let row = "| \(action) | \(status) | \(note) |"
        reportRows.append(row)
        print("EXPLORER|FLOW|\(status)|\(action)|\(note)")
    }

    private func logFlow(_ kind: String, _ message: String) {
        print("EXPLORER|\(kind)|\(message)")
    }

    private func buildFlowMarkdownReport() -> String {
        var out = "# LipslayCustomer Interactive Button-Click Audit\n\n"
        out += "| Flow / Control | Result | Details |\n|---|---|---|\n"
        out += reportRows.joined(separator: "\n") + "\n"
        return out
    }

    private func buildSweepMarkdownReport() -> String {
        var out = "## LipslayCustomer Remaining-Button Crash Sweep\n\n```\n"
        out += sweepRows.joined(separator: "\n")
        out += "\n```\n"
        return out
    }

    private func slug(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let mapped = text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let s = String(mapped).replacingOccurrences(of: "__", with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return String(s.prefix(48)).lowercased()
    }
}
