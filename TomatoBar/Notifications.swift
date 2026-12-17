import Foundation
import UserNotifications

enum TBNotification {
    enum Category: String {
        case restStarted
        case restFinished
        case waterReminder
    }

    enum Action: String {
        case skipRest
        case logWater
        case snoozeWater
    }
}

typealias TBNotificationHandler = @MainActor (TBNotification.Action) -> Void

final class TBNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    private var handler: TBNotificationHandler?

    override init() {
        super.init()

        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                print("Error requesting notification authorization: \(error)")
            }
        }

        center.delegate = self

        let actionSkipRest = UNNotificationAction(
            identifier: TBNotification.Action.skipRest.rawValue,
            title: NSLocalizedString("TBTimer.onRestStart.skip.title", comment: "Skip"),
            options: []
        )
        let restStartedCategory = UNNotificationCategory(
            identifier: TBNotification.Category.restStarted.rawValue,
            actions: [actionSkipRest],
            intentIdentifiers: []
        )
        let restFinishedCategory = UNNotificationCategory(
            identifier: TBNotification.Category.restFinished.rawValue,
            actions: [],
            intentIdentifiers: []
        )

        let actionLogWater = UNNotificationAction(
            identifier: TBNotification.Action.logWater.rawValue,
            title: "Log Drink",
            options: []
        )
        let actionSnoozeWater = UNNotificationAction(
            identifier: TBNotification.Action.snoozeWater.rawValue,
            title: "Snooze",
            options: []
        )
        let waterCategory = UNNotificationCategory(
            identifier: TBNotification.Category.waterReminder.rawValue,
            actions: [actionLogWater, actionSnoozeWater],
            intentIdentifiers: []
        )

        center.setNotificationCategories([
            restStartedCategory,
            restFinishedCategory,
            waterCategory,
        ])
    }

    func setActionHandler(handler: @escaping TBNotificationHandler) {
        self.handler = handler
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        willPresent _: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let action = TBNotification.Action(rawValue: response.actionIdentifier),
           let handler {
            Task { @MainActor in
                handler(action)
            }
        }
        completionHandler()
    }

    func send(title: String, body: String, category: TBNotification.Category) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category.rawValue
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if let error {
                print("Error adding notification: \(error)")
            }
        }
    }
}
