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

    private static let normalizedEnumMap: [String: VelStrings] = {
        var map: [String: VelStrings] = [:]
        for item in VelStrings.allCases {
            let rawLower = item.rawValue.lowercased()
            map[rawLower] = item
            let stripped = rawLower.replacingOccurrences(of: "_", with: "")
            map[stripped] = item
            let caseLower = String(describing: item).lowercased()
            map[caseLower] = item
        }
        return map
    }()

    private static let normalizedExtraMap: [String: (en: String, ar: String, ur: String)] = {
        var map: [String: (en: String, ar: String, ur: String)] = [:]
        for (k, v) in extraTable {
            let kl = k.lowercased()
            map[kl] = v
            map[kl.replacingOccurrences(of: "_", with: "")] = v
        }
        return map
    }()

    public static func tr(_ lang: String, _ key: String) -> String {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerKey = normalizedKey.lowercased()
        let strippedKey = lowerKey.replacingOccurrences(of: "_", with: "")
        if let item = VelStrings(rawValue: normalizedKey)
            ?? VelStrings(rawValue: lowerKey)
            ?? normalizedEnumMap[lowerKey]
            ?? normalizedEnumMap[strippedKey] {
            return item.localized(forLanguageCode: lang)
        }
        let code = String(lang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(2))
        if let extra = extraTable[lowerKey] ?? normalizedExtraMap[strippedKey] {
            switch code {
            case "ar": return extra.ar
            case "ur": return extra.ur
            default: return extra.en
            }
        }
        // Humanize any unmapped snake_case identifier so raw keys never leak into UI
        if normalizedKey.contains("_") {
            return normalizedKey
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
                .joined(separator: " ")
        }
        return normalizedKey
    }

    private static let extraTable: [String: (en: String, ar: String, ur: String)] = [
        "new_chat": ("New chat", "دردشة جديدة", "نئی چیٹ"),
        "delete_account": ("Delete Account", "حذف الحساب", "اکاؤنٹ حذف کریں"),
        "delete_account_confirm": ("This permanently deletes your VelCall account and local session.", "سيؤدي هذا إلى حذف حسابك نهائياً.", "یہ آپ کا ویل کال اکاؤنٹ مستقل طور پر حذف کر دے گا۔"),
        "search": ("Search chats", "البحث في الدردشات", "چیٹس تلاش کریں"),
        "search_contacts": ("Search contacts", "البحث في جهات الاتصال", "رابطے تلاش کریں"),
        "new_group": ("New Group", "مجموعة جديدة", "نیا گروپ"),
        "new_contact": ("New Contact", "جهة اتصال جديدة", "نیا رابطہ"),
        "find_contacts": ("Find Friends", "اكتشف الأصدقاء", "دوست تلاش کریں"),
        "contacts_connected": ("Contacts connected", "تم ربط جهات الاتصال", "رابطے منسلک ہو گئے"),
        "edit_profile": ("Edit Profile", "تعديل الملف الشخصي", "پروفائل میں ترمیم کریں"),
        "encryption_active": ("End-to-end encrypted · Active", "مشفر تماماً بين الطرفين · نشط", "مکمل خفیہ کاری · فعال"),
        "velcall_plus": ("VELCALL PLUS · 50% LAUNCH OFFER", "VELCALL PLUS · عرض الإطلاق", "ویل کال پلس · خصوصی پیشکش"),
        "checkout": ("Upgrade", "ترقية", "اپ گریڈ"),
        "checkout_failed": ("Unable to open checkout right now", "تعذر فتح الدفع الآن", "ابھی چیک آؤٹ نہیں کھل سکا"),
        "ghost_stealth_privacy": ("GHOST & STEALTH PRIVACY", "خصوصية الشبح والتخفي", "گھوسٹ اور اسٹیلتھ پرائیویسی"),
        "hide_blue_ticks": ("Hide Blue Read Ticks", "إخفاء علامات القراءة", "پڑھے جانے کے نشان چھپائیں"),
        "hide_online_last_seen": ("Hide Online & Last Seen", "إخفاء الظهور وآخر ظهور", "آن لائن اور لاسٹ سین چھپائیں"),
        "hide_typing_indicator": ("Hide Typing Indicator", "إخفاء مؤشر الكتابة", "ٹائپنگ انڈیکیٹر چھپائیں"),
        "anti_delete_private_vault": ("Anti-Delete Private Vault", "خزنة الرسائل المحذوفة", "اینٹی ڈیلیٹ پرائیویٹ والٹ"),
        "encrypted_backup": ("Encrypted Chat Backup", "النسخ الاحتياطي المشفر", "خفیہ چیٹ بیک اپ"),
        "storage_data": ("Storage & Data", "التخزين والبيانات", "اسٹوریج اور ڈیٹا"),
        "status_hub": ("Status Updates", "تحديثات الحالة", "اسٹیٹس اپ ڈیٹس"),
        "channels_communities": ("Channels & Communities", "القنوات والمجتمعات", "چینلز اور کمیونٹیز"),
        "help_diagnostics": ("Help Centre & Diagnostics", "مركز المساعدة والتشخيص", "مدد مرکز اور تشخیص"),
        "my_status": ("My Status", "حالتي", "میرا اسٹیٹس"),
        "locked": ("Locked", "مقفلة", "لاک شدہ"),
        "lock": ("Lock", "قفل", "لاک"),
        "unlock": ("Unlock", "فتح القفل", "ان لاک"),
        "pin": ("Pin", "تثبيت", "پن کریں"),
        "pin_invalid": ("Incorrect PIN", "رمز غير صحيح", "غلط پن"),
        "pin_prompt_message": ("Enter your 6-digit PIN to unlock chats.", "أدخل رمز PIN لفتح الدردشات.", "لاک چیٹس کھولنے کے لیے پن درج کریں۔"),
        "favourite": ("Favourite", "مفضلة", "پسندیدہ"),
        "favourites": ("Favourites", "المفضلة", "پسندیدہ"),
        "archive": ("Archive", "أرشفة", "آرکائیو"),
        "unarchive": ("Unarchive", "إلغاء الأرشفة", "ان آرکائیو"),
        "archived_chats": ("Archived", "المؤرشفة", "آرکائیو چیٹس"),
        "broadcast_lists": ("Broadcast Lists", "قوائم البث", "براڈکاسٹ لسٹس"),
        "draft": ("Draft", "مسودة", "ڈرافٹ"),
        "mark_unread": ("Unread", "غير مقروءة", "ان ریڈ"),
        "mark_read": ("Read", "مقروءة", "پڑھا ہوا"),
        "schedule_call": ("Schedule Call", "جدولة مكالمة", "کال شیڈول کریں"),
        "voice_status": ("Voice Status", "حالة صوتية", "وائس اسٹیٹس"),
        "scan_qr": ("Scan Code", "مسح الرمز", "کوڈ اسکین کریں"),
        "my_qr": ("My Code", "رمزي", "میرا کوڈ"),
        "app_lock": ("Face ID App Lock", "قفل التطبيق بـ Face ID", "فیس آئی ڈی ایپ لاک"),
        "contact_info": ("Contact Info", "معلومات الاتصال", "رابطے کی معلومات"),
        "group_info": ("Group Info", "معلومات المجموعة", "گروپ کی معلومات"),
        "media_links_docs": ("Media, Links & Docs", "الوسائط والروابط والمستندات", "میڈیا، لنکس اور دستاویزات"),
        "tap_to_return_call": ("Tap to return to call", "اضغط للعودة للمكالمة", "کال پر واپس جانے کے لیے دبائیں"),
        "mute": ("Mute", "كتم", "خاموش"),
        "typing": ("typing…", "يكتب الآن…", "لکھ رہا ہے…"),
        "online": ("Online", "متصل الآن", "آن لائن"),
        "message": ("Message", "رسالة", "پیغام"),
        "done": ("Done", "تم", "مکمل"),
        "cancel": ("Cancel", "إلغاء", "منسوخ"),
        "save": ("Save", "حفظ", "محفوظ کریں"),
        "delete": ("Delete", "حذف", "حذف کریں"),
        "block": ("Block", "حظر", "بلاک"),
        "blocked": ("Blocked", "محظور", "بلاک شدہ"),
        "report": ("Report", "إبلاغ", "رپورٹ"),
        "reported": ("Report submitted", "تم إرسال البلاغ", "رپورٹ بھیج دی گئی"),
        "logout": ("Log out", "تسجيل الخروج", "لاگ آؤٹ"),
        "logout_confirm": ("Log out of VelCall on this iPhone?", "هل تريد تسجيل الخروج؟", "کیا آپ لاگ آؤٹ کرنا چاہتے ہیں؟"),
        "system": ("System", "النظام", "سسٹم"),
        "glacier_pearl": ("Glacier Pearl", "لؤلؤي فاتح", "گلیشیئر پرل"),
        "noir_titanium": ("Noir Titanium", "تيتانيوم داكن", "نوئر ٹائٹینیم"),
        "velcall_user": ("VelCall Member", "مستخدم VelCall", "ویل کال ممبر"),
        "no_chats_title": ("No chats yet", "لا توجد دردشات بعد", "ابھی کوئی چیٹ نہیں"),
        "no_chats_subtitle": ("Tap the gold pencil to start an encrypted conversation.", "اضغط على القلم لبدء محادثة مشفرة.", "نئی گفتگو شروع کرنے کے لیے پنسل دبائیں۔"),
        "no_groups_title": ("No groups yet", "لا توجد مجموعات بعد", "ابھی کوئی گروپ نہیں"),
        "no_groups_subtitle": ("Create a group to chat and host HD rooms.", "أنشئ مجموعة للدردشة والمكالمات الجماعية.", "گروپ چیٹ اور کال کے لیے نیا گروپ بنائیں۔"),
        "no_unread_title": ("All caught up", "تمت قراءة كل الرسائل", "تمام پیغامات پڑھ لیے گئے"),
        "no_results": ("No matches found", "لا توجد نتائج", "کوئی نتیجہ نہیں ملا"),
        "no_results_subtitle": ("Try a different name or keyword.", "جرّب اسماً آخر.", "کوئی دوسرا لفظ تلاش کریں۔"),
        "no_contacts": ("No contacts connected yet", "لا توجد جهات اتصال بعد", "ابھی کوئی رابطہ موجود نہیں"),
        "no_contacts_found": ("No matching contacts", "لم يتم العثور على جهات اتصال", "کوئی مماثل رابطہ نہیں ملا"),
        "create": ("Create", "إنشاء", "بنائیں"),
        "create_new": ("Create New", "إنشاء جديد", "نیا بنائیں"),
        "channel": ("Channel", "قناة", "چینل"),
        "community": ("Community", "مجتمع", "کمیونٹی"),
        "discover": ("Discover", "استكشف", "دریافت کریں"),
        "members": ("members", "أعضاء", "ارکان"),
        "linked_groups": ("Linked Groups", "المجموعات المرتبطة", "منسلک گروپس"),
        "link_groups": ("Link Groups", "ربط مجموعات", "گروپس جوڑیں"),
        "start_community_room": ("Start HD Room", "بدء غرفة صوت/فيديو", "ایچ ڈی روم شروع کریں"),
        "name": ("Name", "الاسم", "نام"),
        "group_name": ("Group Name", "اسم المجموعة", "گروپ کا نام"),
        "description": ("Description", "الوصف", "تفصیل"),
        "direct": ("Direct Chat", "محادثة مباشرة", "براہ راست چیٹ"),
        "deleted": ("This message was deleted", "تم حذف هذه الرسالة", "یہ پیغام حذف کر دیا گیا"),
        "invalid_image": ("Could not process image", "تعذر معالجة الصورة", "تصویر پراسیس نہیں ہو سکی"),
        "error": ("Connection unavailable", "الاتصال غير متاح", "کنکشن دستیاب نہیں"),
        "missed": ("Missed", "فائتة", "مس کالز"),
        "video": ("Video", "فيديو", "ویڈیو"),
        "audio": ("Audio", "صوت", "آڈیو"),
        "edit_message": ("Edit", "تعديل", "ترمیم کریں"),
        "edited": ("Edited", "معدّلة", "ترمیم شدہ"),
        "editing_message": ("Editing message", "تعديل الرسالة", "پیغام میں ترمیم"),
        "hd_quality": ("HD Quality", "جودة HD", "ایچ ڈی کوالٹی"),
        "standard_quality": ("Standard", "قياسي", "معیاری"),
        "scan_document": ("Scan Document", "مسح مستند", "دستاویز اسکین کریں"),
        "export_chat": ("Export Chat (.zip)", "تصدير الدردشة (.zip)", "چیٹ ایکسپورٹ (.zip)"),
        "export_with_media": ("Attach Media (.zip)", "مع الوسائط (.zip)", "میڈیا کے ساتھ (.zip)"),
        "export_without_media": ("Without Media (.zip)", "بدون وسائط (.zip)", "میڈیا کے بغیر (.zip)"),
        "message_info": ("Message Info", "معلومات الرسالة", "پیغام کی معلومات"),
        "delivered_at": ("Delivered", "تم التسليم", "پہنچ گیا"),
        "read_at": ("Read", "تمت القراءة", "پڑھ لیا گیا"),
        "view_votes": ("View Votes", "عرض الأصوات", "ووٹس دیکھیں"),
        "save_to_contacts": ("Save to Contacts", "حفظ في جهات الاتصال", "رابطوں میں محفوظ کریں"),
        "passkey_login": ("Sign in with Passkey", "تسجيل الدخول بمفتاح المرور", "پاس کی سے سائن ان کریں"),
        "secret_code": ("Secret Code", "الرمز السري", "سیکرٹ کوڈ"),
        "icloud_auto_backup": ("Auto iCloud Backup", "نسخ تلقائي إلى iCloud", "خودکار آئی کلاؤڈ بیک اپ")
    ]

    public static func isRTL(_ lang: String) -> Bool {
        let code = String(lang.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(2))
        return code == "ar" || code == "ur"
    }

    public static func layoutDirection(for lang: String) -> LayoutDirection {
        isRTL(lang) ? .rightToLeft : .leftToRight
    }
}
