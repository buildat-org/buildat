// SPDX-License-Identifier: Apache-2.0 OR MIT
// [SECURITY_RUN_8] The pieces of an OAuth request a tool or a page sends
// (builtin/accounts/oauth.h): a redirect URI and a resource as /register,
// /authorize and /token read them, HTTP Basic's base64, a token's split,
// and network::query_value() over the form. The input: a byte picks
// what a query_value key is, the rest is the text.
#include "network/api.h"
#include "interface/record.h"
#include <cereal/types/vector.hpp>
#include <random>
#include <algorithm>
#include <cstring>
#include <map>

namespace accounts {
#include "accounts/oauth.h"
}
using namespace accounts;

extern "C" int LLVMFuzzerInitialize(int *argc, char ***argv)
{
	oauth_self_check();
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
	if(size < 1)
		return 0;
	static const char *keys[] = {"rid", "code", "a", "", "client_id",
			"redirect_uri", "code_verifier", "x=y"};
	const ss_ in((const char*)data + 1, size - 1);
	(void)network::query_value(in, keys[data[0] & 7]);
	ss_ host;
	const ss_ o = oauth_url_origin(in, &host);
	// The origin is a prefix of the URL, lower cased
	if(!o.empty() && (o.size() > in.size() || !std::equal(o.begin(), o.end(),
			in.begin(), [](char a, char b){
				return a == (char)tolower((unsigned char)b); })))
		__builtin_trap();
	const ss_ why = oauth_redirect_problem(in);
	// An accepted redirect: an origin, no '@' before its path, http only
	// on a loopback
	if(why.empty() && (o.empty() || (o.compare(0, 8, "https://") != 0 &&
			!oauth_loopback(host))))
		__builtin_trap();
	(void)oauth_resource_norm(in);
	(void)oauth_unbase64(in);
	(void)oauth_url_encode(in);
	(void)oauth_pkce_text(in);
	(void)oauth_not_rebindable(host);
	ss_ gid, secret;
	(void)oauth_split(in, "bao_", gid, secret);
	return 0;
}
