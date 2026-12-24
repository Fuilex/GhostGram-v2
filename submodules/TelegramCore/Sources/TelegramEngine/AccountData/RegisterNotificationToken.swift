import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi


public enum NotificationTokenType {
    case aps(encrypt: Bool)
    case voip
}

func _internal_unregisterNotificationToken(account: Account, token: Data, type: NotificationTokenType, otherAccountUserIds: [PeerId.Id]) -> Signal<Never, NoError> {
    let mappedType: Int32
    switch type {
        case .aps:
            mappedType = 1
        case .voip:
            mappedType = 9
    }
    return account.network.request(Api.functions.account.unregisterDevice(tokenType: mappedType, token: hexString(token), otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })))
    |> retryRequest
    |> ignoreValues
}

func _internal_registerNotificationToken(account: Account, token: Data, type: NotificationTokenType, sandbox: Bool, otherAccountUserIds: [PeerId.Id], excludeMutedChats: Bool) -> Signal<Bool, NoError> {
    return masterNotificationsKey(account: account, ignoreDisabled: false)
    |> mapToSignal { masterKey -> Signal<Bool, NoError> in
        let mappedType: Int32
        var keyData = Data()
        switch type {
            case let .aps(encrypt):
                mappedType = 1
                if encrypt {
                    keyData = masterKey.data
                }
            case .voip:
                mappedType = 9
                keyData = masterKey.data
        }
        var flags: Int32 = 0
        if excludeMutedChats {
            flags |= 1 << 0
        }
        return account.network.request(Api.functions.account.registerDevice(flags: flags, tokenType: mappedType, token: hexString(token), appSandbox: sandbox ? .boolTrue : .boolFalse, secret: Buffer(data: keyData), otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })))
        |> map { _ -> Bool in
            return true
        }
        |> `catch` { error -> Signal<Bool, NoError> in
            if error.errorDescription == "TOKEN_WAS_INVALIDATED" {
                return .single(false)
            } else {
                return .single(true)
            }
        }
    }
}

// GHOST: Sideload Push — Telegram Web Push (token_type = 10) registration & unregistration.
func _internal_registerWebPushToken(account: Account, subscriptionJson: String, otherAccountUserIds: [PeerId.Id], excludeMutedChats: Bool) -> Signal<Bool, NoError> {
    var flags: Int32 = 0
    if excludeMutedChats {
        flags |= 1 << 0
    }
    return account.network.request(Api.functions.account.registerDevice(
        flags: flags,
        tokenType: 10,
        token: subscriptionJson,
        appSandbox: .boolFalse,
        secret: Buffer(data: Data()),
        otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })
    ))
    |> map { result -> Bool in
        if case .boolTrue = result {
            return true
        }
        return false
    }
    |> `catch` { _ -> Signal<Bool, NoError> in
        return .single(false)
    }
}

func _internal_unregisterWebPushToken(account: Account, subscriptionJson: String, otherAccountUserIds: [PeerId.Id]) -> Signal<Never, NoError> {
    return account.network.request(Api.functions.account.unregisterDevice(
        tokenType: 10,
        token: subscriptionJson,
        otherUids: otherAccountUserIds.map({ $0._internalGetInt64Value() })
    ))
    |> `catch` { _ -> Signal<Api.Bool, NoError> in
        return .single(.boolFalse)
    }
    |> ignoreValues
}
