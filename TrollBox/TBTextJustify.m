//
//  TBTextJustify.m — global justification for descriptive text.
//
//  The user asked that every multi-line / descriptive text be justified
//  (flush left AND right) with automatic hyphenation. Section header and
//  footer text is drawn by UIKit, so rather than touching every screen we
//  justify UITableViewHeaderFooterView's label here, once, for the whole
//  app. Single-line headers are visually unaffected (justification only
//  changes non-last lines). Re-entrancy is guarded with an associated
//  marker so setting attributedText never loops.
//
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static const void *kTBJustifiedMarker = &kTBJustifiedMarker;

static void TBJustifyLabel(UILabel *l) {
    if (!l || l.text.length == 0) return;
    NSString *marker = objc_getAssociatedObject(l, kTBJustifiedMarker);
    if ([marker isEqualToString:l.text]) return;   // already done for this text

    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentJustified;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    ps.hyphenationFactor = 1.0;   // break long French words instead of big gaps

    NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
    attrs[NSParagraphStyleAttributeName] = ps;
    if (l.font) attrs[NSFontAttributeName] = l.font;
    if (l.textColor) attrs[NSForegroundColorAttributeName] = l.textColor;

    NSString *text = l.text;
    l.attributedText = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    objc_setAssociatedObject(l, kTBJustifiedMarker, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

@implementation UITableViewHeaderFooterView (TBJustify)

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SEL sel = @selector(layoutSubviews);
        Method m = class_getInstanceMethod(self, sel);
        IMP orig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^(UITableViewHeaderFooterView *s) {
            ((void (*)(id, SEL))orig)(s, sel);
            @try { TBJustifyLabel(s.textLabel); } @catch (NSException *e) {}
        });
        method_setImplementation(m, repl);
    });
}

@end
