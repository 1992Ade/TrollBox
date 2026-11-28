#import "TBL10n.h"

NSString * const TBL10nDidChangeNotification = @"TBL10nDidChangeNotification";

static NSString * const kTBL10nLangKey = @"TBL10nLanguage";

// Shipped set. Keep in sync with Resources/TBLocalizationBundles/.
static NSString * const kFallbackLang = @"en";

@implementation TBL10n

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)supportedLanguages {
    return @[
        @{@"code": @"en",       @"name": @"English"},
        @{@"code": @"fr",       @"name": @"Français"},
        @{@"code": @"pt",       @"name": @"Português"},
        @{@"code": @"es",       @"name": @"Español"},
        @{@"code": @"it",       @"name": @"Italiano"},
        @{@"code": @"de",       @"name": @"Deutsch"},
        @{@"code": @"zh-Hans",  @"name": @"中文"},
        @{@"code": @"ru",       @"name": @"Русский"},
    ];
}

+ (NSArray<NSString *> *)supportedCodes {
    NSMutableArray *codes = [NSMutableArray array];
    for (NSDictionary *lang in [self supportedLanguages]) {
        [codes addObject:lang[@"code"]];
    }
    return codes;
}

+ (NSString *)currentLanguage {
    NSString *saved = [[NSUserDefaults standardUserDefaults]
                        stringForKey:kTBL10nLangKey];
    NSArray *supported = [self supportedCodes];
    if (saved && [supported containsObject:saved]) return saved;

    // No choice saved yet: try the system preferred language, clamped
    // to the supported set.
    NSString *systemPref = [[NSLocale preferredLanguages] firstObject] ?: kFallbackLang;
    // Strip region: "fr-FR" → "fr", "zh-Hans-CN" → "zh-Hans".
    if ([systemPref hasPrefix:@"zh-Hans"] || [systemPref hasPrefix:@"zh-Hant"]) {
        NSString *script = [systemPref hasPrefix:@"zh-Hans"] ? @"zh-Hans" : @"zh-Hant";
        if ([supported containsObject:script]) return script;
    } else {
        NSString *base = [[systemPref componentsSeparatedByString:@"-"] firstObject];
        if ([supported containsObject:base]) return base;
    }
    return kFallbackLang;
}

+ (void)setLanguage:(NSString *)bcp47 {
    if (![[self supportedCodes] containsObject:bcp47]) return;
    [[NSUserDefaults standardUserDefaults] setObject:bcp47 forKey:kTBL10nLangKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter]
        postNotificationName:TBL10nDidChangeNotification object:nil];
}

// Cache: {lang → {key → translated}}. Rebuilt only on language change
// or first access; keeps hot-path lookups cheap.
+ (NSMutableDictionary *)cache {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    return cache;
}

+ (NSDictionary *)stringsForLanguage:(NSString *)lang {
    NSMutableDictionary *cache = [self cache];
    NSDictionary *hit = cache[lang];
    if (hit) return hit;

    NSString *bundleDir = [[[NSBundle mainBundle] bundlePath]
                            stringByAppendingPathComponent:
                            [NSString stringWithFormat:
                             @"TBLocalizationBundles/%@.lproj", lang]];
    NSString *path = [bundleDir stringByAppendingPathComponent:@"TrollBox.strings"];
    NSDictionary *strings = [NSDictionary dictionaryWithContentsOfFile:path];
    if (!strings) strings = @{};
    cache[lang] = strings;
    return strings;
}

+ (NSString *)s:(NSString *)key {
    if (!key.length) return @"";
    NSString *lang = [self currentLanguage];
    NSString *val = [self stringsForLanguage:lang][key];
    if (val.length) return val;
    // Fallback to English, then to the key itself.
    if (![lang isEqualToString:kFallbackLang]) {
        val = [self stringsForLanguage:kFallbackLang][key];
        if (val.length) return val;
    }
    return key;
}

+ (NSString *)f:(NSString *)key, ... {
    NSString *fmt = [self s:key];
    va_list args;
    va_start(args, key);
    NSString *out = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    return out;
}

@end
