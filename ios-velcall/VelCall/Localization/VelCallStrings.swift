// VelCallStrings.swift
// VelCall iOS localized strings.
// Mirrors Android VelCallStrings.kt keys one-to-one.
// Swift 5.10 · iOS 16.0+ · zero external dependencies.

import Foundation
import SwiftUI

public enum VelStrings: String, CaseIterable, Sendable {

    /// Supported UI languages.
    public enum Language: String, CaseIterable, Sendable {
        case english = "en"
        case arabic = "ar"
        case urdu = "ur"
    }

    // MARK: - Translation keys

    case chats
    case updates
    case channels
    case calls
    case settings
    case searchChats = "search_chats"
    case searchInChat = "search_in_chat"
    case lockedChats = "locked_chats"
    case all
    case unread
    case groups
    case messagePlaceholder = "message_placeholder"
    case editMessage = "edit_message"
    case deleteForMe = "delete_for_me"
    case deleteForEveryone = "delete_for_everyone"
    case messageInfo = "message_info"
    case readBy = "read_by"
    case deliveredTo = "delivered_to"
    case viewOnce = "view_once"
    case opened
    case location
    case contactCard = "contact_card"
    case videoNote = "video_note"
    case stickers
    case gifs
    case callLinks = "call_links"
    case createCallLink = "create_call_link"
    case joinCall = "join_call"
    case groupCall = "group_call"
    case screenShare = "screen_share"
    case stopSharing = "stop_sharing"
    case incomingVoiceCall = "incoming_voice_call"
    case incomingVideoCall = "incoming_video_call"
    case incomingGroupCall = "incoming_group_call"
    case answer
    case decline
    case twoStepPin = "two_step_pin"
    case chatLock = "chat_lock"
    case chatBackup = "chat_backup"
    case backupNow = "backup_now"
    case exportDrive = "export_drive"
    case restoreBackup = "restore_backup"
    case storageAndData = "storage_and_data"
    case manageStorage = "manage_storage"
    case freeUpSpace = "free_up_space"
    case mediaAutoDownload = "media_auto_download"
    case mobileData = "mobile_data"
    case wifi
    case roaming
    case language
    case english
    case arabic
    case urdu
    case communities
    case follow
    case following
    case newChannel = "new_channel"
    case newCommunity = "new_community"
    case contacts
    case profile
    case account
    case privacy
    case notifications
    case callHistory = "call_history"
    case status
    case starredMessages = "starred_messages"
    case channelsAndCommunities = "channels_and_communities"
    case manage
    case searchSettings = "search_settings"
    case linkedDevices = "linked_devices"
    case appearance
    case helpCentre = "help_centre"
    case inviteFriend = "invite_friend"
    case logOut = "log_out"
    case yourProfile = "your_profile"
    case velcallAccount = "velcall_account"
    case pin6Digit = "pin_6_digit"
    case cloudAndDrive = "cloud_and_drive"
    case readAll = "read_all"

    // MARK: - Key

    /// Stable key matching the Android `VelCallStrings.kt` identifier.
    public var key: String { rawValue }

    // MARK: - Localization

    /// Returns the translation for the given `language`.
    public func localized(for language: Language) -> String {
        let value = translations
        switch language {
        case .english: return value.en
        case .arabic: return value.ar
        case .urdu: return value.ur
        }
    }

    /// Convenience overload accepting a raw language or locale code
    /// (`"en"`, `"ar"`, `"ur"`, `"en-US"`, `"ur-PK"`, …).
    /// Unknown codes fall back to English.
    public func localized(forLanguageCode code: String) -> String {
        let normalized = String(code.lowercased().prefix(2))
        return localized(for: Language(rawValue: normalized) ?? .english)
    }

    // MARK: - Private

    private var translations: (en: String, ar: String, ur: String) {
        switch self {
        case .chats:
            return ("Chats", "الدردشات", "چیٹس")
        case .updates:
            return ("Updates", "التحديثات", "اپ ڈیٹس")
        case .channels:
            return ("Channels", "القنوات", "چینلز")
        case .calls:
            return ("Calls", "المكالمات", "کالز")
        case .settings:
            return ("Settings", "الإعدادات", "ترتیبات")
        case .searchChats:
            return ("Search chats", "البحث في الدردشات", "چیٹس تلاش کریں")
        case .searchInChat:
            return ("Search in chat", "البحث في الدردشة", "چیٹ میں تلاش کریں")
        case .lockedChats:
            return ("Locked chats", "الدردشات المقفلة", "لاک شدہ چیٹس")
        case .all:
            return ("All", "الكل", "سب")
        case .unread:
            return ("Unread", "غير مقروءة", "غیر پڑھے ہوئے")
        case .groups:
            return ("Groups", "المجموعات", "گروپس")
        case .messagePlaceholder:
            return ("Message", "رسالة", "پیغام")
        case .editMessage:
            return ("Edit message", "تعديل الرسالة", "پیغام میں ترمیم کریں")
        case .deleteForMe:
            return ("Delete for me", "حذف لي", "صرف میرے لیے حذف کریں")
        case .deleteForEveryone:
            return ("Delete for everyone", "حذف للجميع", "سب کے لیے حذف کریں")
        case .messageInfo:
            return ("Message info", "معلومات الرسالة", "پیغام کی معلومات")
        case .readBy:
            return ("Read by", "قرأها", "پڑھنے والے")
        case .deliveredTo:
            return ("Delivered to", "تم التسليم إلى", "ڈیلیور ہوا")
        case .viewOnce:
            return ("View once", "عرض مرة واحدة", "ایک بار دیکھیں")
        case .opened:
            return ("Opened", "تم الفتح", "کھول دیا گیا")
        case .location:
            return ("Location", "الموقع", "مقام")
        case .contactCard:
            return ("Contact card", "بطاقة جهة اتصال", "رابطہ کارڈ")
        case .videoNote:
            return ("Video note", "ملاحظة فيديو", "ویڈیو نوٹ")
        case .stickers:
            return ("Stickers", "الملصقات", "اسٹیکرز")
        case .gifs:
            return ("GIFs", "صور متحركة", "جی آئی ایف")
        case .callLinks:
            return ("Call links", "روابط المكالمات", "کال لنکس")
        case .createCallLink:
            return ("Create call link", "إنشاء رابط مكالمة", "کال لنک بنائیں")
        case .joinCall:
            return ("Join call", "الانضمام إلى المكالمة", "کال میں شامل ہوں")
        case .groupCall:
            return ("Group call", "مكالمة جماعية", "گروپ کال")
        case .screenShare:
            return ("Screen share", "مشاركة الشاشة", "اسکرین شیئر")
        case .stopSharing:
            return ("Stop sharing", "إيقاف المشاركة", "شیئرنگ روکیں")
        case .incomingVoiceCall:
            return ("Incoming voice call", "مكالمة صوتية واردة", "آنے والی وائس کال")
        case .incomingVideoCall:
            return ("Incoming video call", "مكالمة فيديو واردة", "آنے والی ویڈیو کال")
        case .incomingGroupCall:
            return ("Incoming group call", "مكالمة جماعية واردة", "آنے والی گروپ کال")
        case .answer:
            return ("Answer", "رد", "جواب دیں")
        case .decline:
            return ("Decline", "رفض", "مسترد کریں")
        case .twoStepPin:
            return ("Two-step PIN", "رمز PIN ثنائي الخطوات", "دو مرحلوں والا پن")
        case .chatLock:
            return ("Chat lock", "قفل الدردشة", "چیٹ لاک")
        case .chatBackup:
            return ("Chat backup", "نسخ احتياطي للدردشة", "چیٹ بیک اپ")
        case .backupNow:
            return ("Backup now", "نسخ احتياطي الآن", "ابھی بیک اپ کریں")
        case .exportDrive:
            return ("Export to Drive", "تصدير إلى Drive", "ڈرائیو پر ایکسپورٹ کریں")
        case .restoreBackup:
            return ("Restore backup", "استعادة النسخة الاحتياطية", "بیک اپ بحال کریں")
        case .storageAndData:
            return ("Storage and data", "التخزين والبيانات", "اسٹوریج اور ڈیٹا")
        case .manageStorage:
            return ("Manage storage", "إدارة التخزين", "اسٹوریج کا انتظام کریں")
        case .freeUpSpace:
            return ("Free up space", "تحرير مساحة", "جگہ خالی کریں")
        case .mediaAutoDownload:
            return ("Media auto-download", "التنزيل التلقائي للوسائط", "میڈیا آٹو ڈاؤن لوڈ")
        case .mobileData:
            return ("Mobile data", "بيانات الجوال", "موبائل ڈیٹا")
        case .wifi:
            return ("Wi-Fi", "واي فاي", "وائی فائی")
        case .roaming:
            return ("Roaming", "التجوال", "رومنگ")
        case .language:
            return ("Language", "اللغة", "زبان")
        case .english:
            return ("English", "الإنجليزية", "انگریزی")
        case .arabic:
            return ("Arabic", "العربية", "عربی")
        case .urdu:
            return ("Urdu", "الأردية", "اردو")
        case .communities:
            return ("Communities", "المجتمعات", "کمیونٹیز")
        case .follow:
            return ("Follow", "متابعة", "فالو کریں")
        case .following:
            return ("Following", "تتابع", "فالو کر رہے ہیں")
        case .newChannel:
            return ("New channel", "قناة جديدة", "نیا چینل")
        case .newCommunity:
            return ("New community", "مجتمع جديد", "نیا کمیونٹی")
        case .contacts:
            return ("Contacts", "جهات الاتصال", "رابطے")
        case .profile:
            return ("You", "حسابي", "آپ")
        case .account:
            return ("Account", "الحساب", "اکاؤنٹ")
        case .privacy:
            return ("Privacy", "الخصوصية", "رازداری")
        case .notifications:
            return ("Notifications", "الإشعارات", "اطلاعات")
        case .callHistory:
            return ("Call history", "سجل المكالمات", "کال کی تاریخ")
        case .status:
            return ("Status", "الحالة", "اسٹیٹس")
        case .starredMessages:
            return ("Starred messages", "الرسائل المميزة", "ستار شدہ پیغامات")
        case .channelsAndCommunities:
            return ("Channels and communities", "القنوات والمجتمعات", "چینلز اور کمیونٹیز")
        case .manage:
            return ("Manage", "إدارة", "انتظام کریں")
        case .searchSettings:
            return ("Search settings", "البحث في الإعدادات", "ترتیبات میں تلاش کریں")
        case .linkedDevices:
            return ("Linked devices", "الأجهزة المرتبطة", "منسلک آلات")
        case .appearance:
            return ("Appearance", "المظهر", "ظاہری شکل")
        case .helpCentre:
            return ("Help centre", "مركز المساعدة", "مدد مرکز")
        case .inviteFriend:
            return ("Invite a friend", "دعوة صديق", "دوست کو مدعو کریں")
        case .logOut:
            return ("Log out", "تسجيل الخروج", "لاگ آؤٹ")
        case .yourProfile:
            return ("Your profile", "ملفك الشخصي", "آپ کی پروفائل")
        case .velcallAccount:
            return ("VelCall account", "حساب VelCall", "ویل کال اکاؤنٹ")
        case .pin6Digit:
            return ("6-digit PIN", "رمز PIN مكون من 6 أرقام", "6 ہندسوں کا پن")
        case .cloudAndDrive:
            return ("Cloud and Drive", "السحابة وDrive", "کلاؤڈ اور ڈرائیو")
        case .readAll:
            return ("Read all", "قراءة الكل", "سب پڑھیں")
        }
    }

    public static func tr(_ lang: String, _ key: String) -> String {
        if let item = VelStrings(rawValue: key) {
            return item.localized(forLanguageCode: lang)
        }
        switch key {
        case "new_chat":
            return isRTL(lang) ? (lang.lowercased().hasPrefix("ur") ? "نئی چیٹ" : "دردشة جديدة") : "New chat"
        case "delete_account":
            return isRTL(lang) ? (lang.lowercased().hasPrefix("ur") ? "اکاؤنٹ حذف کریں" : "حذف الحساب") : "Delete Account"
        default:
            return key
        }
    }

    public static func isRTL(_ lang: String) -> Bool {
        let code = String(lang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(2))
        return code == "ar" || code == "ur"
    }

    public static func layoutDirection(for lang: String) -> LayoutDirection {
        isRTL(lang) ? .rightToLeft : .leftToRight
    }
}
