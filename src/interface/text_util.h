// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
#pragma once
#include "core/types.h"
#include <cmath>

namespace interface
{
	// How big it is, as extensions/ui_utils' format_bytes() says it: "512 B",
	// "4.2 KB", "35 MB", "1.6 GB", 1024 a step, one decimal under ten
	static inline ss_ format_bytes(int64_t bytes)
	{
		static const char *units[] = {"B", "KB", "MB", "GB"};
		double n = (double)bytes;
		size_t i = 0;
		while(n >= 1024 && i + 1 < SLEN(units)){
			n /= 1024;
			i++;
		}
		char buf[40];
		if(i == 0)
			snprintf(buf, sizeof buf, "%" PRId64 " B", bytes);
		else if(n < 10)
			snprintf(buf, sizeof buf, "%.1f %s", n, units[i]);
		else
			snprintf(buf, sizeof buf, "%.0f %s", std::floor(n + 0.5), units[i]);
		return buf;
	}
}
