import Foundation
@main struct Check {
    @MainActor static func main() throws {
        let domain = "local.jmb.fixture." + UUID().uuidString
        let prefs = UserDefaults(suiteName: domain)!
        defer { prefs.removePersistentDomain(forName: domain) }
        let empty = UUID(), second = UUID()
        let searchURL = "https://www.google.com/search?q=fixture"
        let searchTabs = [["id": second.uuidString, "url": searchURL, "title": "fixture"]]
        prefs.set(try JSONSerialization.data(withJSONObject: ["tabs": searchTabs, "selected": second.uuidString]), forKey: "mobileSession")
        let launch = MobileBrowser(defaults: prefs)
        precondition(launch.active.url == nil && launch.tabs.count == 2)
        precondition(launch.tabs[1].url?.absoluteString == searchURL && launch.tabs[1].id == second)
        precondition(launch.tabs.allSatisfy { $0.web == nil })
        launch.save()
        let reopened = MobileBrowser(defaults: prefs)
        precondition(reopened.selected == launch.selected && reopened.tabs.count == 2 && reopened.active.url == nil)
        print("PASS mobile cold launch shows JMB Home and reuses it without loading restored pages")

        let home = launch.active
        launch.openSettings()
        let settings = launch.active
        launch.openSettings()
        precondition(settings.isSettings && settings.web == nil && settings === launch.active)
        launch.save()
        precondition(MobileBrowser(defaults: prefs).tabs.count == 2)
        launch.close(settings)
        precondition(launch.active === home)
        launch.add(isPrivate: true)
        launch.openSettings()
        precondition(launch.active.isPrivate && launch.active.isSettings)
        print("PASS mobile native settings reuse, session exclusion, return to Home and private scope")

        let raw = "https://fixtureUser:fixture%40Password@example.invalid:8081/a%2Fb?q=a%26b#section"
        let expected = "https://example.invalid:8081/a%2Fb?q=a%26b#section"
        let rows = [["id": empty.uuidString, "title": "새 탭"], ["id": second.uuidString, "url": raw, "title": raw]]
        prefs.set(try JSONSerialization.data(withJSONObject: ["tabs": rows, "selected": empty.uuidString]), forKey: "mobileSession")
        let browser = MobileBrowser(defaults: prefs)
        func record() throws -> [String: Any] {
            let session = try JSONSerialization.jsonObject(with: prefs.data(forKey: "mobileSession")!) as! [String: Any]
            return (session["tabs"] as! [[String: Any]])[1]
        }
        let restored = try record()
        precondition(browser.tabs.count == 2 && browser.selected == empty && browser.tabs[1].id == second)
        precondition(restored["url"] as? String == expected && restored["title"] as? String == "example.invalid")
        let tab = browser.tabs[1]
        tab.url = URL(string: raw); tab.title = "fixturePassword"; browser.save()
        let saved = try record()
        precondition(saved["url"] as? String == expected && saved["title"] as? String == "example.invalid")
        print("PASS mobile session migration, real save, tab order and IDs")

        let regular = browser.question
        regular.includeScreen = false
        regular.draft = "regular draft"
        browser.add()
        precondition(browser.question === regular && regular.draft == "regular draft")
        browser.add(isPrivate: true)
        let first = browser.question
        precondition(first !== regular && regular.draft.isEmpty && first.draft.isEmpty && !first.includeScreen)
        first.draft = "private draft"
        first.output = "private answer"
        browser.add(isPrivate: true)
        let secondQuestion = browser.question
        precondition(first !== secondQuestion && first.draft.isEmpty && first.output.isEmpty && !secondQuestion.includeScreen)
        secondQuestion.draft = "second private draft"
        secondQuestion.output = "second private answer"
        browser.close(browser.active)
        precondition(secondQuestion.draft.isEmpty && secondQuestion.output.isEmpty)
        let last = browser.question
        last.output = "close to regular"
        browser.close(browser.active)
        precondition(!browser.active.isPrivate && browser.question !== last && last.output.isEmpty)
        precondition(!browser.question.includeScreen)
        print("PASS mobile GPT privacy, ordinary tab continuity, private switch and close")
    }
}
