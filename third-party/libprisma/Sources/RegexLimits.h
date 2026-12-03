#pragma once

// Matching message code is optional. Bound a single regex search before libprisma's
// cumulative work/time budget can check it, and avoid using the worker's call stack.
#ifndef BOOST_REGEX_NON_RECURSIVE
#define BOOST_REGEX_NON_RECURSIVE
#endif
#ifndef BOOST_REGEX_MAX_STATE_COUNT
#define BOOST_REGEX_MAX_STATE_COUNT 100000
#endif
#ifndef BOOST_REGEX_MAX_BLOCKS
#define BOOST_REGEX_MAX_BLOCKS 64
#endif
