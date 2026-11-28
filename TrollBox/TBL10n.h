#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — in-app localisation. NSLocalizedString relies on [NSBundle
// preferredLocalizations] which iOS resolves against the DEVICE's
// language, not any per-app choice. TBL10n lets the user pick fr / en /
// pt / es / it / de / zh-Hans / ru independently, persisted in
// NSUserDefaults, and resolves each string against the right .strings
// file we ship inside the .app bundle.
//
// Shipped languages (TBLocalizationBundles/):
//   Base.lproj/        — English source (also fallback for unmatched keys)
//   fr.lproj/
//   en.lproj/
//   pt.lproj/
//   es.lproj/
//   it.lproj/
//   de.lproj/
//   zh-Hans.lproj/
//   ru.lproj/
//
// Translation is pre-generated with scripts/generate-translations.py
// (OpenAI gpt-4o-mini) and committed; no OpenAI runtime dependency.
//
// Usage: TBL(@"CS.Title") returns the user's picked-language string.
// If the key is missing the macro falls back to English, then to the
// key itself.
#define TBL(key) [TBL10n s:(key)]

// Call TBLF for formatted strings so the format itself is localised:
//   NSString *msg = TBLF(@"RM.FreedFmt", humanBytes);
#define TBLF(key, ...) [TBL10n f:(key), __VA_ARGS__]

extern NSString * const TBL10nDidChangeNotification;

@interface TBL10n : NSObject

// BCP-47 code the user has chosen (fr / en / pt / …). Defaults to the
// system preferred language if none has been picked yet, clamped to
// one of the shipped set.
+ (NSString *)currentLanguage;

// Change the language. Posts TBL10nDidChangeNotification; opened VCs
// observe and refresh their labels.
+ (void)setLanguage:(NSString *)bcp47;

// List of (code, humanName) tuples for the settings picker. Human name
// is spelled in the language itself (Français, Deutsch, 中文…).
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)supportedLanguages;

// Lookup. Falls back to English, then to the key.
+ (NSString *)s:(NSString *)key;
+ (NSString *)f:(NSString *)key, ... NS_FORMAT_FUNCTION(1, 2);

@end

NS_ASSUME_NONNULL_END
