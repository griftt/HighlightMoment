//
//  SDKLocalization.swift
//  VideoAnalysisSDK
//
//  Lightweight localization helper for SDK errors and user-facing status logs.
//  Defaults to clean English strings and resolves overrides from `VideoAnalysisSDK.strings`
//  in the configured bundle (or `Bundle.main`) for system/app localization support.

import Foundation

/// Localization configuration for VideoAnalysisSDK user-facing errors and status messages.
public enum VideoAnalysisLocalization {
    /// Strings table name searched inside `bundle` (defaults to `Bundle.main`).
    public static let tableName = "VideoAnalysisSDK"

    private static let lock = NSLock()
    private static var _bundle: Bundle?

    /// Optional custom bundle containing `VideoAnalysisSDK.strings` localization tables.
    /// When `nil`, falls back to `Bundle.main` and then to built-in English defaults.
    public static var bundle: Bundle? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _bundle
        }
        set {
            lock.lock()
            _bundle = newValue
            lock.unlock()
        }
    }

    internal static func string(_ key: String, default defaultValue: String) -> String {
        let targetBundle = bundle ?? Bundle.main
        return NSLocalizedString(
            key,
            tableName: tableName,
            bundle: targetBundle,
            value: defaultValue,
            comment: ""
        )
    }

    internal static func format(_ key: String, default defaultValue: String, _ args: CVarArg...) -> String {
        let template = string(key, default: defaultValue)
        return String(format: template, arguments: args)
    }
}
