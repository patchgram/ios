import Foundation

var failures = 0
var checks = 0
func check(_ current: String?, _ requested: String?, _ expected: String?, _ label: String) {
    checks += 1
    let result = webAppPageLink(currentUrl: current.flatMap(URL.init(string:)), requestedUrl: requested.flatMap(URL.init(string:)))
    if result != expected { failures += 1; print("FAIL: \(label): expected \(String(describing: expected)), got \(String(describing: result))") }
}
check("https://new.example/captcha", "https://old.example/start", "https://new.example/captcha", "current redirected page wins")
check(nil, "https://app.example/start", "https://app.example/start", "resolved launch URL before loading")
check("about:blank", "https://app.example/start", "https://app.example/start", "blank loading page falls back")
check(nil, nil, nil, "no URL")
check("javascript:alert(1)", nil, nil, "reject JavaScript")
check("data:text/html,test", nil, nil, "reject data URL")
check("file:///tmp/page.html", nil, nil, "reject local file")
check("/relative", nil, nil, "reject relative URL")
check("https:///", nil, nil, "reject missing host")
check("http://app.example:8080/page?q=1", nil, "http://app.example:8080/page?q=1", "retain scheme and port")
check("https://user:password@app.example/path", nil, "https://app.example/path", "remove embedded credentials")
check("https://app.example/#tgWebAppData=private&tgWebAppVersion=9&tgWebAppPlatform=ios", nil, "https://app.example/", "remove launch fragment")
check("https://app.example/?tgWebAppData=private&lang=en&tgWebAppVersion=9", nil, "https://app.example/?lang=en", "remove query launch data")
check("https://app.example/#section", nil, "https://app.example/#section", "retain regular anchor")
check("https://app.example/#/screen?tab=2&tgWebAppData=private&tgWebAppVersion=9", nil, "https://app.example/#/screen?tab=2", "retain hash route and its ordinary parameters")
check("https://app.example/#/screen?tgWebAppData=private", nil, "https://app.example/#/screen", "retain route when all route parameters are removed")
check("https://app.example/#route&tgWebAppData=private&tab=2", nil, "https://app.example/#route&tab=2", "retain mixed route fragment")
check("https://app.example/?x=a%2Bb&x=a+b&empty=&TGWEBAPPDATA=private#tgWebAppStartParam=private", nil, "https://app.example/?x=a%2Bb&x=a+b&empty=", "preserve encoding and duplicate parameters")
check("https://app.example/?%74gWebAppData=private&lang=en", nil, "https://app.example/?lang=en", "encoded launch key")
check(nil, "https://app.example/?page=2#tgWebAppData=private", "https://app.example/?page=2", "fallback URL is sanitized too")
check("https://app.example/#/search/a=b?tgWebAppData=private&tab=2", nil, "https://app.example/#/search/a=b?tab=2", "hash route with equals")
check("https://app.example/#section=a?tgWebAppData=private&tab=2", nil, "https://app.example/#section=a?tab=2", "anchor route with equals")
check("https://app.example/#lang=en&tgWebAppData=private?value=1&tab=2", nil, "https://app.example/#lang=en&tab=2", "launch parameter value containing question mark")
if failures > 0 { print("\(failures) failures / \(checks) checks"); exit(1) }
print("PASS: \(checks) current page, fallback, URL safety and launch-data filtering checks")
