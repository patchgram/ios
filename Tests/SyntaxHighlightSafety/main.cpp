#include <cassert>
#include <chrono>
#include <fstream>
#include <iostream>
#include <pthread.h>
#include "SyntaxHighlighter.h"
#include "TokenList.h"
#include "Highlight.h"

static std::string recursiveGrammar() {
    // A tiny trusted test grammar whose "inside" references itself without consuming
    // input. This exercises libprisma recursion independently of regex backtracking.
    std::string data;
    auto u16 = [&](unsigned n) { data += static_cast<char>(n & 255); data += static_cast<char>(n >> 8); };
    auto string = [&](const std::string& s) { data += static_cast<char>(s.size()); data += s; };
    u16(1); string("/[\\s\\S]+/,,0");
    u16(1); data += char(1); string("nested"); data += char(1); u16(0);
    u16(1); string("recursive"); string("Recursive test"); u16(0);
    return data;
}

static std::string flattened(const TokenList& tokens) {
    std::string text;
    for (auto i = tokens.begin(); i != tokens.end(); ++i) {
        if (i->isSyntax()) {
            text += flattened(dynamic_cast<const Syntax&>(*i).children());
        } else {
            text += dynamic_cast<const Text&>(*i).value();
        }
    }
    return text;
}
static bool plain(const TokenList& tokens) {
    auto i = tokens.begin();
    if (i == tokens.end() || i->isSyntax()) return false;
    return ++i == tokens.end();
}
static void* run(void* data) {
    auto& highlighter = *static_cast<SyntaxHighlighter*>(data);
    std::string repeated;
    for (int i = 0; i < 2000; ++i) repeated += "#const ";
    auto start = std::chrono::steady_clock::now();
    for (const auto& language : highlighter.languages()) {
        auto tokens = highlighter.tokenize(repeated, language.first);
        assert(plain(tokens) && "Oversized single line must bypass grammar matching");
        assert(flattened(tokens) == repeated && "Preserve complete code text");
    }
    assert(std::chrono::steady_clock::now() - start < std::chrono::seconds(2));
    // Exact reported rich-message payload: BrightScript, 14005 bytes on one line.
    std::string reportedCode = repeated + "a = 1";
    auto reported = highlighter.tokenize(reportedCode, "brightscript");
    assert(plain(reported));
    assert(flattened(reported) == reportedCode);
    // Newlines must not provide a way around the single-line input guard.
    std::string wrappedReported;
    for (int i = 0; i < 2000; ++i) wrappedReported += "#const\n";
    wrappedReported += "a = 1";
    auto wrapped = highlighter.tokenize(wrappedReported, "brightscript");
    assert(flattened(wrapped) == wrappedReported);
    std::string manyLines;
    for (int i = 0; i < 10000; ++i) manyLines += "#const\n";
    auto large = highlighter.tokenize(manyLines, "javascript");
    assert(plain(large));
    assert(flattened(large) == manyLines);
    for (const std::string language : {"javascript", "swift", "python", "cpp"}) {
        std::string code = "const answer = 42;\n";
        auto tokens = highlighter.tokenize(code, language);
        assert(!plain(tokens) && "Ordinary code retains syntax colors");
        assert(flattened(tokens) == code);
    }
    std::string nested;
    for (int i = 0; i < 80; ++i) nested += "`a${";
    nested += "value";
    for (int i = 0; i < 80; ++i) nested += "}`";
    auto deep = highlighter.tokenize(nested, "javascript");
    assert(flattened(deep) == nested);
    SyntaxHighlighter cyclic(recursiveGrammar());
    std::string recursiveText = "unconsumed text";
    auto recursionLimited = cyclic.tokenize(recursiveText, "recursive");
    assert(plain(recursionLimited) && "Recursive grammars must fall back before exhausting worker stack");
    assert(flattened(recursionLimited) == recursiveText);
    Pattern costly("(.+)+xyz", boost::regex_constants::ECMAScript);
    std::string backtracking(1024, ' ');
    bool success = false;
    size_t position = 0;
    bool limitThrown = false;
    try { costly.match(success, position, backtracking); }
    catch (const std::runtime_error&) { limitThrown = true; }
    assert(limitThrown && "Stop a pathological regex and propagate its limit to the tokenizer");
    Pattern manyStates("(.+)+xyz" + std::string(500, 'z'), boost::regex_constants::ECMAScript);
    std::string permittedLine(2048, ' ');
    auto searchStart = std::chrono::steady_clock::now();
    position = 0;
    try { manyStates.match(success, position, permittedLine); }
    catch (const std::runtime_error&) {}
    assert(std::chrono::steady_clock::now() - searchStart < std::chrono::milliseconds(500)
        && "The regex state ceiling must also cap the N*S*S heuristic");
    auto unknown = highlighter.tokenize(repeated, "unknown-language");
    assert(flattened(unknown) == repeated);
    std::cout << "Syntax highlighter: all languages reject oversized lines, large input and deep grammar fall back; ordinary code retains colors and all content survives\n";
    return nullptr;
}
int main(int argc, char** argv) {
    std::ifstream stream(argv[1], std::ios::binary);
    std::string grammars((std::istreambuf_iterator<char>(stream)), {});
    SyntaxHighlighter highlighter(grammars);
    pthread_attr_t attr;
    assert(pthread_attr_init(&attr) == 0);
    assert(pthread_attr_setstacksize(&attr, 512 * 1024) == 0);
    pthread_t thread;
    assert(pthread_create(&thread, &attr, run, &highlighter) == 0);
    assert(pthread_join(thread, nullptr) == 0);
    pthread_attr_destroy(&attr);
}
