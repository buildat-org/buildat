// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// builtin/accounts: what accounts.cpp and accounts_web.cpp both make and
// compare names and codes by
#pragma once
#include "core/types.h"
#include <cctype>
#include <cstring>
#include <random>

namespace accounts
{

// Failed logins on one connection before it has to reconnect
static const int MAX_LOGIN_FAILURES = 5;

// A code to type: no 0/O or 1/I to mistake for each other
static ss_ random_code(size_t n)
{
	static const char *alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
	std::random_device rd;
	ss_ s;
	for(size_t i = 0; i < n; i++)
		s += alphabet[rd() % 32];
	return s;
}

static ss_ upper(ss_ s)
{
	for(char &c : s)
		c = (char)toupper((unsigned char)c);
	return s;
}

// A name no new account takes: "client<digits>" is what an app calls a
// peer that has not logged in (apps/vanilla's player_name_of), and an
// account of that name was the same player to it ([SECURITY_RUN_1]);
// "guest<digits>" a guest's ([HC_GUEST_PLAY]). One already made keeps
// logging in.
static bool reserved_name(const ss_ &name)
{
	for(const char *prefix : {"CLIENT", "GUEST"}){
		const size_t n = strlen(prefix);
		if(name.size() <= n || upper(name.substr(0, n)) != prefix)
			continue;
		bool digits = true;
		for(size_t i = n; i < name.size(); i++)
			digits = digits && isdigit((unsigned char)name[i]);
		if(digits)
			return true;
	}
	return false;
}

}
// vim: set noet ts=4 sw=4:
