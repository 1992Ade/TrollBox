// TrollBox — __TB_TITLE__ level (pure StevenBlack list)
// List: StevenBlack/hosts __TB_VARIANT__, __TB_DATE__ — __TB_COUNT__ entries.
// https://github.com/StevenBlack/hosts — https://github.com/1992Ade/TrollBox
//
// Only what StevenBlack lists is blocked: no keyword rules, no exceptions,
// no DNS lookups. A host is blocked when it, or one of its parent domains,
// is in the list (entries already covered by a listed parent are left out
// to keep the file small — same result). The allowlist (Facebook/Instagram
// login + your own allowed domains) is checked first and always wins.
//
// Built by MYbloXX/scripts/merge-stevenblack.py (CI) and by TrollBox's
// Refresh (ABMainViewController.m) from this same template.
var TB_BLOCK = "__TB_BLOCK__";
var TB_ALLOW = "__TB_ALLOW__";
var TB_SINK = "PROXY 0.0.0.0:53";
var tbBlocked = {}, tbAllowed = {};
(function () {
    var a = TB_BLOCK.split("|"), i;
    for (i = 0; i < a.length; i++) if (a[i]) tbBlocked[a[i]] = 1;
    a = TB_ALLOW.split("|");
    for (i = 0; i < a.length; i++) if (a[i]) tbAllowed[a[i]] = 1;
})();

function tbListed(table, host) {
    for (var d = host; ; ) {
        if (Object.prototype.hasOwnProperty.call(table, d)) return true;
        var i = d.indexOf(".");
        if (i < 0) return false;
        d = d.substring(i + 1);
    }
}

function FindProxyForURL(url, host) {
    var h = String(host).toLowerCase();
    if (h.charAt(h.length - 1) === ".") h = h.substring(0, h.length - 1);
    if (tbListed(tbAllowed, h)) return "DIRECT";
    if (tbListed(tbBlocked, h)) return TB_SINK;
    return "DIRECT";
}
