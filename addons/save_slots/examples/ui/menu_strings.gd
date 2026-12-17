class_name SSSaveMenuStrings
extends RefCounted
## The single translation dictionary for every ready-made menu.
##
## All menu scripts show their text through Godot's `tr()` with the English
## source string as the key. This file is the one place that knows the other
## languages: `install_translations()` builds one `Translation` resource per
## locale from the dictionaries below and registers it with
## `TranslationServer`, so `tr("Save")` becomes "حفظ" when the game's locale
## is Arabic — no per-menu translation code, no .po files to ship.
##
## To add a language: add one `const` dictionary (English key -> translation)
## and one line in `install_translations()`. To change a wording: change the
## English key here AND in the menu that calls `tr()` with it (the key is the
## English text itself).
##
## RTL: Arabic (and other RTL locales) also need the menu's layout flipped.
## `SSSlotMenuBase` does that automatically from its `locale` export (or the
## game's current locale) — see `is_rtl_locale()`.

static var _installed := false

## English source string -> Arabic. Keys must match the `tr()` call sites
## character for character.
const AR := {
	"Empty slot": "خانة فارغة",
	"New Game": "لعبة جديدة",
	"Corrupted save": "حفظة تالفة",
	"Save %d": "حفظة %d",
	"Save": "حفظ",
	"Load": "تحميل",
	"Rename": "إعادة تسمية",
	"Delete": "حذف",
	"Copy": "نسخ",
	"Export": "تصدير",
	"Backups": "نسخ احتياطية",
	"Sure?": "متأكد؟",
	"OK": "موافق",
	"Close": "إغلاق",
	"Continue": "متابعة",
	"Quit to Title": "العودة للقائمة الرئيسية",
	"Resume": "استئناف",
	"Save Game": "حفظ اللعبة",
	"Load Game": "تحميل اللعبة",
	"Paused": "إيقاف مؤقت",
	"Profiles": "الملفات الشخصية",
	"Profile": "ملف شخصي",
	"Select": "اختيار",
	"Create Profile": "إنشاء ملف شخصي",
	"Profile name…": "اسم الملف الشخصي…",
	"Active": "نشط",
	"Delete profile": "حذف الملف الشخصي",
	"Sync Conflict": "تعارض في المزامنة",
	"Keep This Device": "الاحتفاظ بنسخة هذا الجهاز",
	"Keep Other Device": "الاحتفاظ بالنسخة الأخرى",
	"Keep Both": "الاحتفاظ بالنسختين",
	"This Device": "هذا الجهاز",
	"Other Device": "الجهاز الآخر",
	"Import Save": "استيراد حفظة",
	"Import": "استيراد",
	"Paste save code…": "الصق كود الحفظة…",
	"Timeline": "الخط الزمني",
	"Settings": "الإعدادات",
	"Quit": "خروج",
	"Manual": "يدوي",
	"Autosave": "حفظ تلقائي",
	"Backup": "نسخة احتياطية",
	"Valid": "سليمة",
	"Corrupted": "تالفة",
	"Difficulty": "الصعوبة",
	"Chapter": "الفصل",
	"Playtime": "وقت اللعب",
	"Backup %d": "نسخة احتياطية %d",
	"Restore": "استعادة",
	"SaveManager autoload is missing.": "إضافة SaveManager غير مفعّلة.",
	"SaveManager autoload is missing. Enable the Savestead plugin first.": "إضافة SaveManager غير مفعّلة. فعّل إضافة Savestead أولاً.",
	"Slot %d has no save to load.": "الخانة %d لا تحتوي على حفظة للتحميل.",
	"Loading slot %d…": "جارٍ تحميل الخانة %d…",
	"Loaded slot %d.": "تم تحميل الخانة %d.",
	"Could not load slot %d: %s": "تعذّر تحميل الخانة %d: %s",
	"There is no save to continue yet.": "لا توجد حفظة بعد للمتابعة.",
	"Saving to slot %d…": "جارٍ الحفظ في الخانة %d…",
	"Saved to slot %d.": "تم الحفظ في الخانة %d.",
	"Could not save to slot %d: %s": "تعذّر الحفظ في الخانة %d: %s",
	"Save to slot %d failed: %s": "فشل الحفظ في الخانة %d: %s",
	"Slot %d deleted.": "تم حذف الخانة %d.",
	"Press Delete again to remove slot %d.": "اضغط «حذف» مرة أخرى لحذف الخانة %d.",
	"Slot %d renamed to \"%s\".": "تمت إعادة تسمية الخانة %d إلى «%s».",
	"Slot %d name cleared.": "تم مسح اسم الخانة %d.",
	"Slot name… (Enter to confirm)": "اسم الخانة… (Enter للتأكيد)",
	"No empty slot — delete a save first.": "لا توجد خانة فارغة — احذف حفظة أولاً.",
	"Slot %d already has a save.": "الخانة %d تحتوي على حفظة بالفعل.",
	"New game started in slot %d.": "بدأت لعبة جديدة في الخانة %d.",
	"Could not start a new game: %s": "تعذّر بدء لعبة جديدة: %s",
	"Slot %d is empty.": "الخانة %d فارغة.",
	"Slot %d — this save is damaged and cannot be loaded.": "الخانة %d — هذه الحفظة تالفة ولا يمكن تحميلها.",
	"Backups: %d": "نسخ احتياطية: %d",
	"Difficulty: %s": "الصعوبة: %s",
	"Copied slot %d to slot %d.": "تم نسخ الخانة %d إلى الخانة %d.",
	"Could not copy slot %d: %s": "تعذّر نسخ الخانة %d: %s",
	"Exported slot %d to %s (code copied).": "تم تصدير الخانة %d إلى %s (تم نسخ الكود).",
	"Could not export slot %d: %s": "تعذّر تصدير الخانة %d: %s",
	"Imported into slot %d.": "تم الاستيراد إلى الخانة %d.",
	"Could not import: %s": "تعذّر الاستيراد: %s",
	"Paste a save code first.": "الصق كود حفظة أولاً.",
	"Backup %d restored into slot %d.": "تمت استعادة النسخة الاحتياطية %d إلى الخانة %d.",
	"Could not restore backup %d: %s": "تعذّر استعادة النسخة الاحتياطية %d: %s",
	"Press Restore again to replace slot %d.": "اضغط «استعادة» مرة أخرى لاستبدال الخانة %d.",
	"Profile \"%s\" created.": "تم إنشاء الملف الشخصي «%s».",
	"Could not create profile.": "تعذّر إنشاء الملف الشخصي.",
	"Switched to profile \"%s\".": "تم التبديل إلى الملف الشخصي «%s».",
	"Could not switch profile.": "تعذّر التبديل للملف الشخصي.",
	"Could not delete profile.": "تعذّر حذف الملف الشخصي.",
	"Profile deleted.": "تم حذف الملف الشخصي.",
	"Press Delete again to remove this profile.": "اضغط «حذف» مرة أخرى لحذف هذا الملف الشخصي.",
	"Type a profile name first.": "اكتب اسم الملف الشخصي أولاً.",
	"Both saves have the same history.": "الحفظتان لهما نفس السجل.",
	"This device's save is newer.": "حفظة هذا الجهاز أحدث.",
	"The other save is newer.": "الحفظة الأخرى أحدث.",
	"Both saves changed separately — choose one.": "تغيّرت الحفظتان بشكل منفصل — اختر واحدة.",
	"Could not compare the saves.": "تعذّرت مقارنة الحفظتين.",
	"Conflict resolved: kept this device's save.": "تم حل التعارض: تم الاحتفاظ بحفظة هذا الجهاز.",
	"Conflict resolved: kept the other save.": "تم حل التعارض: تم الاحتفاظ بالحفظة الأخرى.",
	"Conflict resolved: kept both saves.": "تم حل التعارض: تم الاحتفاظ بالحفظتين.",
	"Could not resolve the conflict: %s": "تعذّر حل التعارض: %s",
	"Kept both: this device's save was copied to slot %d.": "تم الاحتفاظ بالنسختين: نُسخت حفظة هذا الجهاز إلى الخانة %d.",
	"No save on this device to compare.": "لا توجد حفظة على هذا الجهاز للمقارنة.",
	"Achievement unlocked: %s": "تم فتح إنجاز: %s",
	"Checkpoint: %s": "نقطة حفظ: %s",
}


## Register every locale dictionary with TranslationServer. Safe to call
## many times (menus call it in _ready); it only installs once.
static func install_translations() -> void:
	if _installed:
		return
	_installed = true
	var ar := Translation.new()
	ar.set_locale("ar")
	for key in AR:
		ar.add_message(key, str(AR[key]))
	TranslationServer.add_translation(ar)


## True when the locale reads right-to-left (Arabic, Hebrew, Persian, Urdu).
static func is_rtl_locale(locale: String) -> bool:
	var lang := locale.split("_")[0].split("-")[0].to_lower()
	return lang in ["ar", "he", "fa", "ur"]


## Apply a locale to a menu: set the game's locale (when non-empty) and flip
## the menu's layout direction for RTL locales. Empty `locale` leaves the
## game's locale untouched and follows it for the layout direction.
static func apply_locale_to(control: Control, locale: String) -> void:
	var effective := locale
	if effective == "":
		effective = TranslationServer.get_locale()
	else:
		TranslationServer.set_locale(effective)
	if is_rtl_locale(effective):
		control.layout_direction = Control.LAYOUT_DIRECTION_RTL
	else:
		control.layout_direction = Control.LAYOUT_DIRECTION_LOCALE
