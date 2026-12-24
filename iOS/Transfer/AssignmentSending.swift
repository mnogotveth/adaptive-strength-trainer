// Передача задания на день на часы через applicationContext.
// Задание приходит из RootTabView, сеансом связи владеет RecordsStore. Передавать ли его
// и какой словарь отправить, решает Shared/Transfer/AssignmentTransfer.swift.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import WatchConnectivity

enum AssignmentDelivery: Equatable {
    /// Связь с часами ещё не готова или задания пока нет.
    case waiting
    /// Система приняла задание. Дошло ли оно до часов, этот способ не сообщает.
    case queued
    case failed(String)

    var text: String {
        switch self {
        case .waiting: "План будет передан на часы"
        case .queued: "План передаётся на часы"
        case .failed(let reason): "План не передан: \(reason)"
        }
    }

    /// Связь к этому моменту проверена: `AssignmentOutbox.nextStep`.
    @MainActor
    static func send(_ assignment: DayAssignment) -> AssignmentDelivery {
        do {
            // Поверх последнего отправленного: в том же словаре едет подтверждение приёма записей.
            let session = WCSession.default
            try session.updateApplicationContext(
                Transfer.context(session.applicationContext, replacingAssignment: assignment, sentAt: Date()))
            return .queued
        } catch let error as PlanJSON.FormatError {
            return .failed(error.userText)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

extension WatchLink {
    /// Состояние связи сейчас. isPaired и isWatchAppInstalled верны только после активации.
    @MainActor
    static var current: WatchLink {
        guard WCSession.isSupported() else { return .unsupported }
        let session = WCSession.default
        guard session.activationState == .activated else { return .inactive }
        guard session.isPaired else { return .notPaired }
        return session.isWatchAppInstalled ? .ready : .appNotInstalled
    }
}
