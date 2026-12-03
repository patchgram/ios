#include "SyntaxHighlighter.h"
#include "LanguageTree.h"
#include "TokenList.h"
#include <chrono>
#include <stdexcept>

struct SyntaxHighlighter::Budget
{
    size_t remainingOperations = 8192;
    const std::chrono::steady_clock::time_point deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(50);

    void check(size_t depth)
    {
        if (depth >= 32 || remainingOperations == 0 || std::chrono::steady_clock::now() >= deadline)
        {
            throw std::runtime_error("Syntax highlighting resource limit");
        }
        --remainingOperations;
    }
};

SyntaxHighlighter::SyntaxHighlighter(const std::string& path)
{
    m_tree = std::make_shared<LanguageTree>();
    m_tree->load(path);
}

TokenList SyntaxHighlighter::tokenize(const std::string& text, const std::string& language)
{
    if (text.size() > 16 * 1024)
    {
        return TokenList(text);
    }
    size_t lineLength = 0;
    for (const char c : text)
    {
        if (c == '\n' || c == '\r')
        {
            lineLength = 0;
        }
        else if (++lineLength > 2048)
        {
            return TokenList(text);
        }
    }
    const Grammar* grammar = m_tree->find(language);
    if (grammar)
    {
        try
        {
            Budget budget;
            return tokenize(text, grammar, budget, 0);
        }
        catch (const std::exception&)
        {
            // Preserve all text. Highlighting must never make a message unusable.
            return TokenList(text);
        }
    }

    return TokenList(text);
}

std::map<std::string, std::string> SyntaxHighlighter::languages() const
{
    return m_tree->keys();
}

TokenList SyntaxHighlighter::tokenize(std::string_view text, const Grammar* grammar, Budget& budget, size_t depth)
{
    budget.check(depth);
    TokenList tokenList(text);
    matchGrammar(text, tokenList, grammar, tokenList.head, 0, nullptr, budget, depth);

    return tokenList;
}

void SyntaxHighlighter::matchGrammar(std::string_view text, TokenList& tokenList, const Grammar* grammar, TokenListPtr startNode, size_t startPos, RematchOptions* rematch, Budget& budget, size_t depth)
{
    budget.check(depth);
    for (const auto& token : grammar->tokens)
    {
        int x = 0;
        for (auto j = token.cbegin(); j != token.cend(); ++j)
        {
            budget.check(depth);
            if (rematch && rematch->j == x && rematch->token == token.name())
            {
                return;
            }

            const auto& pattern = *j;
            const auto& inside = pattern->inside();
            const bool greedy = pattern->greedy();

            size_t pos = startPos;

            // iterate the token list and keep track of the current token/string position
            for (TokenListPtr currentNode = startNode->next;
                currentNode != tokenList.head;
                pos += currentNode->length(), currentNode = currentNode->next)
            {
                budget.check(depth);
                if (rematch && pos >= rematch->reach)
                {
                    break;
                }

                if (tokenList.length > text.length())
                {
                    // Something went terribly wrong, ABORT, ABORT!
                    return;
                }

                if (currentNode->isSyntax())
                {
                    continue;
                }

                const auto& currentText = dynamic_cast<Text&>(*currentNode);
                std::string_view str = currentText.value();

                auto removeCount = 1; // this is the to parameter of removeBetween
                std::string_view match;
                bool matchSuccess = false;
                size_t matchIndex = pos;

                if (greedy)
                {
                    match = pattern->match(matchSuccess, matchIndex, text);
                    if (!matchSuccess || matchIndex >= text.length())
                    {
                        break;
                    }

                    auto from = matchIndex;
                    auto to = matchIndex + match.length();
                    auto p = pos;

                    // find the node that contains the match
                    p += currentNode->length();
                    while (from >= p)
                    {
                        currentNode = currentNode->next;
                        p += currentNode->length();
                    }
                    // adjust pos (and p)
                    p -= currentNode->length();
                    pos = p;

                    // the current node is a Token, then the match starts inside another Token, which is invalid
                    if (currentNode->isSyntax())
                    {
                        continue;
                    }

                    // find the last node which is affected by this match
                    for (TokenListPtr k = currentNode;
                        k != tokenList.head && (p < to || !k->isSyntax());
                        k = k->next)
                    {
                        removeCount++;
                        p += k->length();
                    }
                    removeCount--;

                    // replace with the new match
                    str = text.substr(pos, p - pos);
                    matchIndex -= pos;
                }
                else
                {
                    matchIndex = 0;
                    match = pattern->match(matchSuccess, matchIndex, str);
                    if (!matchSuccess)
                    {
                        continue;
                    }
                }

                auto from = matchIndex;
                auto before = str.substr(0, from);
                auto after = str.substr(from + match.length());

                auto reach = pos + str.length();
                if (rematch && reach > rematch->reach)
                {
                    rematch->reach = reach;
                }

                TokenListPtr removeFrom = currentNode->prev;

                if (before.size())
                {
                    removeFrom = tokenList.addAfter(removeFrom, before);
                    pos += before.length();
                }

                tokenList.removeRange(removeFrom, removeCount);

                TokenList tokenEntries = [&]() {
                    if (inside)
                    {
                        return tokenize(match, inside, budget, depth + 1);
                    }
                    else
                    {
                        return TokenList(match);
                    }
                }();

                currentNode = tokenList.addAfter(removeFrom, token.name(),
                    std::move(tokenEntries),
                    pattern->alias(),
                    match.size());

                if (after.size())
                {
                    tokenList.addAfter(currentNode, after);
                }

                if (removeCount > 1)
                {
                    // at least one Token object was removed, so we have to do some rematching
                    // this can only happen if the current pattern is greedy
                    RematchOptions nestedRematch = {
                        .token = token.name(),
                        .reach = reach,
                        .j = x
                    };

                    matchGrammar(text, tokenList, grammar, currentNode->prev, pos, &nestedRematch, budget, depth + 1);

                    // the reach might have been extended because of the rematching
                    if (rematch && nestedRematch.reach > rematch->reach)
                    {
                        rematch->reach = nestedRematch.reach;
                    }
                }
            }

            ++x;
        }
    }
}
