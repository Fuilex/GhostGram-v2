load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Feature module GGSideloadPush (GhostGram v2):
# 1. Local background notifications (UNUserNotificationCenter + audio session keep-alive)
#    for sideloaded builds where APNs entitlements do not match upstream Telegram certificates.
# 2. Telegram Web Push (token_type = 10) registration for a self-hosted relay (Cloudflare Worker)
#    delivering via Bark, ntfy, custom webhook, or personal APNs .p8 key.
swift_library(
    name = "GGSideloadPush",
    module_name = "GGSideloadPush",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Ghostgram/GGCore:GGCore",
        "//Ghostgram/GGHooks:GGHooks",
        "//Ghostgram/GGSettingsUI:GGSettingsUI",
        "//Ghostgram/Features/Shared:GGFeaturesShared",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/AppBundle:AppBundle",
        "//submodules/AvatarNode:AvatarNode",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponent",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/PromptUI:PromptUI",
        "//submodules/UndoUI:UndoUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "GGSideloadPushTests",
    srcs = [
        "Sources/GGSideloadPushCrypto.swift",
        "Tests/GGSideloadPushTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
)
