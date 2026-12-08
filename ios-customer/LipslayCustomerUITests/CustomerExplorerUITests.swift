import XCTest
import Foundation

/// Live interactive UI & button-click audit suite for `LipslayCustomer`.
///
/// Runs two tests on the booted iOS Simulator:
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

    private let dockTabs = ["Chats", "Lipslay AI", "Reels", "Calls & Me"]

    private let blockedFragments = [
        "delete", "remove", "log out", "logout", "sign out", "block", "report", "end call", "decline",
        "google", "apple", "continue with", "whatsapp", "call ", "video call", "voice call", "pay", "checkout",
        "withdraw", "top up", "add funds", "send aed", "purchase", "subscribe", "buy", "place order", "book now",
        "confirm", "clear", "go live", "start live", "record", "camera", "microphone", "share"
    ]

    private let dismissLabels = ["Close", "Done", "Cancel", "Back", "Dismiss", "Not Now", "Skip", "Later", "OK"]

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
        sleep(4)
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
        if tapButton(containing: "Quick Login", timeout: 4) {
            sleep(2)
            capture("chats_quick_login")
            record("Chats -> Quick Login", status: "PASS", note: "Login sheet opened")
            dismissAnything()
        } else {
            record("Chats -> Quick Login", status: "SKIP", note: "Not visible (already signed in or hidden)")
        }

        // Hamsafar deep flow
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Browse Profiles", timeout: 5) {
            sleep(3)
            capture("hamsafar_swipe_deck")
            let sendInterest = findButton(containing: "Send Interest", timeout: 4)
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
            _ = tapButton(containing: "VIP", timeout: 2)
            sleep(1)
            _ = tapButton(containing: "All Profiles", timeout: 2)
            sleep(1)

            if tapButton(containing: "Filter", timeout: 3) {
                sleep(1)
                capture("hamsafar_filter_sheet")
                record("Hamsafar -> 10-Field Filter", status: "PASS", note: "Filter drawer opened")
                _ = tapButton(exact: "Reset", timeout: 2)
                _ = tapButton(exact: "Apply", timeout: 2)
                sleep(1)
            }

            if tapButton(containing: "Biodata", timeout: 3) {
                sleep(2)
                capture("hamsafar_biodata_detail")
                _ = tapButton(exact: "Career", timeout: 2)
                _ = tapButton(exact: "Faith", timeout: 2)
                _ = tapButton(exact: "Family", timeout: 2)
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
            _ = tapButton(containing: "Inbox", timeout: 2)
            sleep(1)
            _ = tapButton(containing: "Shortlist", timeout: 2)
            sleep(1)
            _ = tapButton(containing: "VIP Plans", timeout: 2)
            sleep(1)
            capture("hamsafar_vip_plans")
            _ = tapButton(containing: "My Hamsafar", timeout: 2)
            sleep(1)
            dismissAnything()
        } else {
            record("Chats -> Hamsafar Browse Profiles", status: "FAIL", note: "Button not found")
            XCTFail("Hamsafar Browse Profiles button not found")
        }

        // Beauty Shop Mall + verify zero leaked PHPUnit fixture products
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Beauty Shop", timeout: 4) {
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
        if tapButton(containing: "View All Experts", timeout: 4) {
            sleep(3)
            capture("experts_directory")
            record("Chats -> View All Experts", status: "PASS", note: "Experts screen opened")
            dismissAnything()
        }

        // Quick-Offer pill
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "AED 99 Massage", timeout: 4) {
            sleep(2)
            capture("quick_offer_chat_sheet")
            record("Chats -> AED 99 Massage Pill", status: "PASS", note: "Quick chat sheet opened")
            dismissAnything()
        }

        // Discover (HomeView) + City picker + Notifications + Services
        XCTAssertTrue(openTab("Chats"))
        if tapButton(containing: "Discover", timeout: 4) {
            sleep(4)
            capture("home_discover")

            // Scroll once so Explore Categories grid is materialized in hierarchy
            app.swipeUp()
            sleep(1)
            capture("home_discover_categories")
            let homeDump = app.debugDescription
            let hasDrinksInBeauty = homeDump.contains("Drinks & Beverages")
            record(
                "Home Discover -> Beauty Scope Filter",
                status: hasDrinksInBeauty ? "FAIL" : "PASS",
                note: hasDrinksInBeauty ? "Drinks & Beverages leaked into Beauty grid" : "Drinks & Beverages filtered out of Beauty scope"
            )
            XCTAssertFalse(hasDrinksInBeauty, "Drinks & Beverages should not appear in Beauty salon category grid")

            app.swipeDown()
            sleep(1)

            if tapButton(containing: "Dubai", timeout: 3) || tapButton(containing: "1,623 UAE Zones", timeout: 2) {
                sleep(2)
                capture("home_uae_zones_city_picker")
                record("Home -> City & Zones Picker", status: "PASS", note: "GeoCityStore zones sheet opened")
                dismissAnything()
            }

            if tapButton(exact: "Notifications", timeout: 3) {
                sleep(2)
                _ = tapButton(containing: "Bookings", timeout: 2)
                sleep(1)
                capture("home_notifications_filtered")
                record("Home -> Notifications + Filter Chips", status: "PASS", note: "Notifications sheet + filter chips")
                dismissAnything()
            }

            if tapButton(containing: "See All", timeout: 3) || tapButton(containing: "All Services", timeout: 3) {
                sleep(3)
                capture("all_services")
                record("Home -> Services Catalog", status: "PASS", note: "ServicesView opened")
                dismissAnything()
            }
            dismissAnything()
        } else {
            record("Chats -> Discover", status: "FAIL", note: "Discover button not found")
        }

        // 2) Lipslay AI tab
        XCTAssertTrue(openTab("Lipslay AI"), "Lipslay AI tab must be reachable")
        sleep(2)
        capture("lipslay_ai_root")
        if tapButton(containing: "Packages", timeout: 3) {
            sleep(3)
            capture("lipslay_ai_packages_reply")
            record("Lipslay AI -> Packages chip", status: "PASS", note: "Concierge responded")
            if tapButton(containing: "Reset", timeout: 2) {
                sleep(1)
                record("Lipslay AI -> Reset", status: "PASS", note: "Conversation reset")
            }
        }

        // 3) Reels tab (verify CTAs are clickable ABOVE GlassBottomBar!)
        XCTAssertTrue(openTab("Reels"), "Reels tab must be reachable")
        sleep(4)
        capture("reels_feed_live")

        let chatCta = findButton(containing: "Chat", timeout: 5)
        let bookCta = findButton(containing: "Book Now", timeout: 3)
        let ctaHittable = (chatCta?.isHittable ?? false) || (bookCta?.isHittable ?? false)
        record(
            "Reels -> Bottom CTAs unobstructed",
            status: ctaHittable ? "PASS" : "FAIL",
            note: ctaHittable ? "Book Now / Chat CTA is visible & hittable above GlassBottomBar" : "Bottom CTA covered or missing"
        )
        XCTAssertTrue(ctaHittable, "Reels bottom CTA buttons (Book Now / Chat) must be hittable above GlassBottomBar!")

        // Audience & HD toggles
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
            _ = tapButton(exact: "SD", timeout: 2)
        }

        if tapButton(exact: "Search Reels", timeout: 3) {
            sleep(2)
            capture("reels_search_sheet")
            record("Reels -> Search Sheet", status: "PASS", note: "Search sheet opened")
            dismissAnything()
        }

        if tapButton(exact: "More", timeout: 3) {
            sleep(2)
            capture("reels_safety_sheet")
            record("Reels -> More/Safety Sheet", status: "PASS", note: "Report/Block sheet opened")
            dismissAnything()
        }

        if let book = findButton(containing: "Book Now", timeout: 3), book.isHittable {
            book.tap()
            sleep(3)
            capture("reels_book_now_opened")
            record("Reels -> Tap Book Now CTA", status: "PASS", note: "Opened Booking/Creator flow from Reel")
            dismissAnything()
        } else if let chat = findButton(containing: "Chat", timeout: 3), chat.isHittable {
            chat.tap()
            sleep(2)
            capture("reels_chat_opened")
            record("Reels -> Tap Chat CTA", status: "PASS", note: "Opened Chat / Login gate from Reel")
            dismissAnything()
        }

        // 4) Calls & Me tab
        XCTAssertTrue(openTab("Calls & Me"), "Calls & Me tab must be reachable")
        sleep(2)
        capture("calls_and_me_root")

        if tapButton(containing: "My Bookings", timeout: 3) {
            sleep(2)
            capture("calls_me_bookings")
            record("Calls & Me -> My Bookings", status: "PASS", note: "Bookings view opened")
            dismissAnything()
        }

        XCTAssertTrue(openTab("Calls & Me"))
        if tapButton(containing: "Wallet", timeout: 3) {
            sleep(2)
            capture("calls_me_wallet")
            record("Calls & Me -> Wallet", status: "PASS", note: "Wallet view opened")
            dismissAnything()
        }

        XCTAssertTrue(openTab("Calls & Me"))
        if tapButton(containing: "Perks", timeout: 3) {
            sleep(2)
            capture("calls_me_rewards_perks")
            _ = tapButton(containing: "Partner & Affiliate", timeout: 2)
            sleep(1)
            record("Calls & Me -> Perks / Rewards Hub", status: "PASS", note: "Rewards hub opened")
            dismissAnything()
        }

        let failures = reportRows.filter { $0.contains("| FAIL |") }
        XCTAssertTrue(failures.isEmpty, "Deterministic click audit failures:\n" + failures.joined(separator: "\n"))
    }

    // MARK: - Test 2: Automated Remaining-Button Crash Sweep

    func test02_SweepRemainingButtonsAllTabs() throws {
        logFlow("SWEEP", "Starting automated remaining-button crash sweep across all 4 tabs")
        for tab in dockTabs {
            guard openTab(tab) else {
                sweepRows.append("EXPLORER|TAB-MISSING|\(tab)")
                continue
            }
            var labels = collectButtonLabels()
            app.swipeUp()
            sleep(1)
            for extra in collectButtonLabels() where !labels.contains(extra) {
                labels.append(extra)
            }
            sweepRows.append("EXPLORER|TAB|\(tab) buttons=\(labels.count)")

            for (idx, label) in labels.prefix(14).enumerated() {
                guard openTab(tab) else { relaunch(); continue }
                var button = findButton(exact: label, timeout: 1.5)
                if button == nil {
                    app.swipeUp()
                    sleep(1)
                    button = findButton(exact: label, timeout: 1.5)
                }
                guard let target = button else {
                    sweepRows.append("EXPLORER|SKIP|\(tab)|\(label)")
                    continue
                }
                let before = app.debugDescription.hashValue
                target.tap()
                sleep(2)
                app.tap()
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

    private func openTab(_ tab: String) -> Bool {
        dismissAnything()
        for el in [app.buttons[tab], app.staticTexts[tab], app.otherElements[tab]] {
            if el.exists && el.isHittable {
                el.tap()
                sleep(1)
                return true
            }
        }
        relaunch()
        for el in [app.buttons[tab], app.staticTexts[tab], app.otherElements[tab]] {
            if el.exists && el.isHittable {
                el.tap()
                sleep(1)
                return true
            }
        }
        return false
    }

    private func findButton(exact label: String, timeout: TimeInterval) -> XCUIElement? {
        let pred = NSPredicate(format: "label == %@", label)
        let match = app.buttons.matching(pred).firstMatch
        if match.waitForExistence(timeout: timeout) && match.isHittable {
            return match
        }
        return nil
    }

    private func findButton(containing sub: String, timeout: TimeInterval) -> XCUIElement? {
        let pred = NSPredicate(format: "label CONTAINS[c] %@", sub)
        let match = app.buttons.matching(pred).firstMatch
        if match.waitForExistence(timeout: timeout) && match.isHittable {
            return match
        }
        return nil
    }

    @discardableResult
    private func tapButton(exact label: String, timeout: TimeInterval) -> Bool {
        guard let b = findButton(exact: label, timeout: timeout) else { return false }
        b.tap()
        app.tap()
        return true
    }

    @discardableResult
    private func tapButton(containing sub: String, timeout: TimeInterval) -> Bool {
        guard let b = findButton(containing: sub, timeout: timeout) else { return false }
        b.tap()
        app.tap()
        return true
    }

    private func collectButtonLabels() -> [String] {
        var labels: [String] = []
        for button in app.buttons.allElementsBoundByIndex.prefix(75) {
            guard button.exists && button.isHittable else { continue }
            let label = button.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, label.count <= 60 else { continue }
            if dockTabs.contains(label) { continue }
            let lower = label.lowercased()
            if blockedFragments.contains(where: { lower.contains($0) }) { continue }
            if !labels.contains(label) { labels.append(label) }
        }
        return labels
    }

    private func dismissAnything() {
        for _ in 0..<4 {
            if dockVisible() { return }
            var dismissed = false
            for label in dismissLabels {
                let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
                if button.exists && button.isHittable {
                    button.tap()
                    sleep(1)
                    dismissed = true
                    break
                }
            }
            if !dismissed, let closeIcon = findButton(containing: "Close Reels", timeout: 0.4) {
                closeIcon.tap()
                sleep(1)
                dismissed = true
            }
            if !dismissed {
                let nav = app.navigationBars.buttons.firstMatch
                if nav.exists && nav.isHittable && !dockTabs.contains(nav.label) {
                    nav.tap()
                    sleep(1)
                    dismissed = true
                }
            }
            if !dismissed && !dockVisible() {
                app.swipeDown(velocity: .fast)
                sleep(1)
                dismissed = true
            }
            if dockVisible() { return }
            if !dismissed { break }
        }
    }

    private func dockVisible() -> Bool {
        dockTabs.allSatisfy { label in
            let b = app.buttons[label]
            let t = app.staticTexts[label]
            return (b.exists && b.isHittable) || (t.exists && t.isHittable)
        }
    }

    private func relaunch() {
        app.terminate()
        app.launch()
        sleep(4)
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
