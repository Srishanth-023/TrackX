import Flutter
import UIKit
import UserNotifications
import CryptoKit

final class IosNotifications: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard
    private let local = LocalKeychain(service: "trackx.notifications.v1")
    private var channel: FlutterMethodChannel?
    private var permissionAllowed = false
    private var owner: String? {
        get { defaults.string(forKey: "notificationOwner") }
        set { defaults.set(newValue, forKey: "notificationOwner") }
    }
    private var preferences: [String: Any] {
        get { defaults.dictionary(forKey: "notifications.\(owner ?? "")") ?? [:] }
        set { if let account = owner { defaults.set(newValue, forKey: "notifications.\(account)") } }
    }
    private let switches = ["enabled","daily","weekly","monthly","cash","digital","update","recovery","details","private"]
    private let numbers = ["dailyTime":1260,"weeklyTime":540,"monthlyTime":540,"weeklyDay":1,"snooze":30,
                           "cashThreshold":20000,"digitalThreshold":50000]
    private let recurringIds = ["trackx.daily","trackx.weekly","trackx.monthly"]
    private func on(_ key: String) -> Bool { preferences[key] as? Bool ?? (key == "private") }
    private func number(_ key: String) -> Int { preferences[key] as? Int ?? numbers[key]! }
    private func store(_ key: String, _ value: Any?) {
        var values = preferences; values[key] = value; preferences = values
    }
    private func accountKey(_ args: [String: Any]) -> String? { try? scopedKey(args, uid: "owner") }
    private func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func register(_ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "trackx/notifications", binaryMessenger: messenger)
        self.channel = channel
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "daily", actions: [
                UNNotificationAction(identifier: "record", title: "Record expense", options: [.foreground]),
                UNNotificationAction(identifier: "later", title: "Remind me later", options: [])
            ], intentIdentifiers: [], options: [.hiddenPreviewsShowTitle]),
            UNNotificationCategory(identifier: "reminder", actions: [
                UNNotificationAction(identifier: "record", title: "Review expense", options: [.foreground])
            ], intentIdentifiers: [], options: [])
        ])
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(nil); return }
            self.handle(call, result)
        }
    }

    private func clear() {
        if let account = owner {
            try? local.clear("items." + account)
            try? local.clear("route." + account)
        }
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
    private func allowed(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }
    private func status(_ result: @escaping FlutterResult) {
        let account = owner
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.owner == account else { result(nil); return }
                self.permissionAllowed = self.allowed(settings.authorizationStatus)
                var output: [String: Any] = [:]
                self.switches.forEach { output[$0] = self.on($0) }
                self.numbers.keys.forEach { output[$0] = self.number($0) }
                output["allowed"] = self.allowed(settings.authorizationStatus)
                output["asked"] = settings.authorizationStatus != .notDetermined
                output["blocked"] = [String]()
                result(output)
            }
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let key = accountKey(args)
        if call.method == "bind" {
            if key != owner { clear(); owner = key }
            refresh()
            result(nil); return
        }
        if call.method == "syncCustomReminders" {
            guard let key = key, key == owner else { result(nil); return }
            syncCustom(args["items"] as? [[String: Any]] ?? [])
            result(nil); return
        }
        if call.method == "consumeReminderActions" { result([]); return }
        guard key != nil && key == owner else { result(nil); return }
        switch call.method {
        case "status": status(result)
        case "refresh": refresh(); status(result)
        case "system":
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            result(nil)
        case "request":
            guard on("enabled") else { result(nil); return }
            center.getNotificationSettings { settings in
                if settings.authorizationStatus == .notDetermined {
                    self.center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                        DispatchQueue.main.async { self.refresh(); result(nil); self.channel?.invokeMethod("permission", arguments: nil) }
                    }
                } else { DispatchQueue.main.async { result(nil) } }
            }
        case "save":
            guard let field = args["key"] as? String else { result(nil); return }
            if switches.contains(field), let value = args["value"] as? Bool {
                store(field, value)
            } else if numbers[field] != nil, let value = args["value"] as? Int {
                let valid: ClosedRange<Int>
                switch field {
                case "weeklyDay": valid = 1...7
                case "snooze": valid = 5...120
                case "cashThreshold", "digitalThreshold": valid = 1...100000000
                default: valid = 0...1439
                }
                if valid.contains(value) {
                    if field.hasSuffix("Threshold") && number(field) != value {
                        store("below_" + field.replacingOccurrences(of: "Threshold", with: ""), nil)
                    }
                    store(field, value)
                }
            }
            if !on("enabled") { clear() }
            if !on("daily") { center.removePendingNotificationRequests(withIdentifiers: ["trackx.snooze"]) }
            for category in ["daily","weekly","monthly","cash","digital","recovery"] where !on(category) {
                center.removeDeliveredNotifications(withIdentifiers: ["trackx." + category])
            }
            if field == "private" || field == "details" { center.removeAllDeliveredNotifications() }
            refresh()
            status(result)
        case "route":
            guard let account = owner,
                  let data = try? local.read("route." + account),
                  let route = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { result(nil); return }
            try? local.clear("route." + account)
            result(route)
        case "wallets":
            evaluate("cash", args["cash"] as? Int); evaluate("digital", args["digital"] as? Int)
            result(nil)
        case "recovery":
            if let operation = args["operation"] as? String {
                if on("enabled") && on("recovery") && preferences["operation"] as? String != digest(operation) {
                    if post("recovery", title: "Transaction verification required", body: "An interrupted operation needs your attention.", route: "recovery") {
                        store("operation", digest(operation))
                    }
                }
            } else {
                store("operation", nil)
                center.removeDeliveredNotifications(withIdentifiers: ["trackx.recovery"])
            }
            result(nil)
        case "preview":
            result(post("preview", title: "Preview · TrackX", body: "Illustrative notification. Keep your records up to date.", route: nil))
        case "clearCustomReminders":
            if let account = owner { try? local.clear("items." + account) }
            center.getPendingNotificationRequests { requests in
                self.center.removePendingNotificationRequests(withIdentifiers: requests.filter { $0.identifier.hasPrefix("trackx.custom.") }.map(\.identifier))
            }
            result(nil)
        default: result(FlutterMethodNotImplemented)
        }
    }

    private func content(_ title: String, _ body: String, route: String?) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = (TrackXPlatform.testing ? "Testing · " : "") + title
        content.body = body
        if let account = owner, let route = route { content.userInfo = ["owner": account, "route": route] }
        return content
    }

    private func refresh() {
        guard let account = owner, on("enabled") else { return }
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard self.owner == account && self.on("enabled") else { return }
                self.permissionAllowed = self.allowed(settings.authorizationStatus)
                self.scheduleRecurring()
            }
        }
    }

    private func scheduleRecurring() {
        center.removePendingNotificationRequests(withIdentifiers: recurringIds)
        guard permissionAllowed else { return }
        for category in ["daily", "weekly", "monthly"] where on(category) {
            var date = DateComponents()
            date.hour = number(category + "Time") / 60
            date.minute = number(category + "Time") % 60
            if category == "weekly" {
                date.weekday = number("weeklyDay") % 7 + 1
                date.timeZone = TimeZone(identifier: "Asia/Kolkata")
            }
            if category == "monthly" { date.day = 1; date.timeZone = TimeZone(identifier: "Asia/Kolkata") }
            let route = category == "daily" ? "debit" : category
            let notice = content(category == "daily" ? "Time to track your expenses" :
                (category == "weekly" ? "Your week in numbers" : "Review your monthly report"),
                category == "daily" ? "Keep today’s records up to date." : "Review the previous completed reporting period.",
                route: route)
            if category == "daily" { notice.categoryIdentifier = "daily" }
            center.add(UNNotificationRequest(identifier: "trackx." + category, content: notice,
                trigger: UNCalendarNotificationTrigger(dateMatching: date, repeats: true)))
        }
    }
    @discardableResult
    private func post(_ kind: String, title: String, body: String, route: String?) -> Bool {
        guard owner != nil && permissionAllowed && on("enabled") && (kind == "preview" || on(kind)) else { return false }
        center.add(UNNotificationRequest(identifier: "trackx." + kind,
            content: content(title, body, route: route), trigger: nil))
        return true
    }
    private func evaluate(_ wallet: String, _ value: Int?) {
        guard on("enabled"), on(wallet), let paise = value, (0...100000000).contains(paise) else { return }
        if paise >= number(wallet + "Threshold") {
            store("below_" + wallet, false)
            center.removeDeliveredNotifications(withIdentifiers: ["trackx." + wallet])
        } else if preferences["below_" + wallet] as? Bool != true {
            let detail = on("details") && !on("private") ? String(format: "Balance at alert ₹%.2f", Double(paise) / 100) :
                "Review your wallet."
            if post(wallet, title: "Your \(wallet.capitalized) balance is low", body: detail, route: "wallet") {
                store("below_" + wallet, true)
            }
        }
    }

    private func syncCustom(_ items: [[String: Any]]) {
        guard let account = owner, on("enabled") else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let upcoming = items.filter { (($0["triggerAtMillis"] as? NSNumber)?.int64Value ?? 0) > now }
            .sorted { (($0["triggerAtMillis"] as? NSNumber)?.int64Value ?? 0) < (($1["triggerAtMillis"] as? NSNumber)?.int64Value ?? 0) }
        var records: [String: [String: Any]] = [:]
        for item in upcoming.prefix(50) {
            guard let reminder = item["reminderId"] as? String, let occurrence = item["occurrenceKey"] as? String,
                  let at = item["triggerAtMillis"] as? NSNumber else { continue }
            let key = digest("\(reminder)/\(occurrence)/\(at)")
            records[key] = item
        }
        guard let data = try? JSONSerialization.data(withJSONObject: records),
              (try? local.write(data, account: "items." + account)) != nil else { return }
        center.getPendingNotificationRequests { requests in
            DispatchQueue.main.async {
                guard self.owner == account && self.on("enabled") else { return }
                self.center.removePendingNotificationRequests(withIdentifiers: requests.filter { $0.identifier.hasPrefix("trackx.custom.") }.map(\.identifier))
                for (key, item) in records {
                    guard let at = item["triggerAtMillis"] as? NSNumber else { continue }
                    let seconds = at.doubleValue / 1000 - Date().timeIntervalSince1970
                    guard seconds > 0 else { continue }
                    let notice = self.content("TrackX payment reminder", "Open TrackX to review and confirm the expense.", route: "custom")
                    notice.userInfo["record"] = key
                    notice.categoryIdentifier = "reminder"
                    self.center.add(UNNotificationRequest(identifier: "trackx.custom." + key,
                        content: notice, trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async {
            defer { completionHandler() }
            let info = response.notification.request.content.userInfo
            guard let account = self.owner, self.on("enabled"), info["owner"] as? String == account,
                  let route = info["route"] as? String,
                  response.actionIdentifier != UNNotificationDismissActionIdentifier else { return }
            if response.actionIdentifier == "later", route == "debit", self.on("daily") {
                let day = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
                if self.preferences["snoozedDay"] as? Double != day {
                    self.store("snoozedDay", day)
                    let notice = self.content("Time to track your expenses", "Here’s your reminder.", route: "debit")
                    self.center.add(UNNotificationRequest(identifier: "trackx.snooze", content: notice,
                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: Double(self.number("snooze") * 60), repeats: false)))
                }
                return
            }
            var payload: [String: Any] = ["route": route, "at": Int64(response.notification.date.timeIntervalSince1970 * 1000)]
            if route == "custom" {
                guard let id = info["record"] as? String,
                      let bytes = try? self.local.read("items." + account),
                      let records = try? JSONSerialization.jsonObject(with: bytes) as? [String: [String: Any]],
                      let item = records[id] else { return }
                // The shared Debit form checks the reminder and asks for confirmation.
                payload = item
                payload["route"] = "reminder_debit"
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                try? self.local.write(data, account: "route." + account)
                self.channel?.invokeMethod("opened", arguments: nil)
            }
        }
    }
}
