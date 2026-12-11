// http://www.apache.org/licenses/LICENSE-2.0
// Copyright 2026 Perttu Ahola <celeron55@gmail.com>
//
// [FP_FURNITURE_GLB] "buildat_server --fp-glb-child <max_tris>": the floor
// planner's reader of an uploaded GLB, started by its module
// (apps/floorplanner/main/main.cpp's start_model_job()) with its limits
// set. Here: no descriptor to open and a seccomp filter of the calls
// reading stdin, computing and writing stdout need; then the GLB from
// stdin through glb::sanitize() and glb::Out to stdout.
#if defined(__linux__) && !defined(__EMSCRIPTEN__)
#define STB_IMAGE_IMPLEMENTATION
#define STB_IMAGE_STATIC
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_STDIO
#define STBI_MAX_DIMENSIONS 8192
#include <STB/stb_image.h>
#define GLB_SANITIZE
#include "../../apps/floorplanner/main/glb.h"
#include <cstddef>
#include <cstdlib>
#include <unistd.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>

static bool glb_seccomp()
{
#if defined(__x86_64__) || defined(__aarch64__)
	const long ok[] = {SYS_read, SYS_write, SYS_mmap, SYS_munmap,
		SYS_mremap, SYS_brk, SYS_madvise, SYS_mprotect, SYS_futex,
		SYS_exit, SYS_exit_group, SYS_rt_sigreturn, SYS_rt_sigprocmask,
		SYS_getpid, SYS_gettid, SYS_tgkill, SYS_getrandom,
		SYS_clock_gettime, SYS_sched_yield};
	const size_t n = sizeof ok / sizeof ok[0];
	std::vector<struct sock_filter> f;
	f.push_back(BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
			offsetof(struct seccomp_data, arch)));
#if defined(__x86_64__)
	f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_X86_64, 1, 0));
#else
	f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, AUDIT_ARCH_AARCH64, 1, 0));
#endif
	f.push_back(BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS));
	f.push_back(BPF_STMT(BPF_LD | BPF_W | BPF_ABS,
			offsetof(struct seccomp_data, nr)));
	for(size_t i = 0; i < n; i++)
		f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, (uint32_t)ok[i],
				(uint8_t)(n - i), 0));
	f.push_back(BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS));
	f.push_back(BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW));
	struct sock_fprog prog = {(unsigned short)f.size(), f.data()};
	return prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == 0 &&
			prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog) == 0;
#else
	// simplified: the rlimits alone on other architectures
	return true;
#endif
}

int fp_glb_child(const char *max_tris)
{
	struct rlimit r = {0, 0};
	setrlimit(RLIMIT_NOFILE, &r);
	// (reserved at the memfd's size: grown by doubling, a 200 MB GLB
	// could take twice that of the address space)
	std::string in;
	struct stat st;
	if(fstat(0, &st) == 0 && st.st_size > 0 && (size_t)st.st_size <= glb::MAX_FILE)
		in.reserve(st.st_size);
	if(!glb_seccomp())
		return 1;
	char buf[65536];
	for(;;){
		const ssize_t k = read(0, buf, sizeof buf);
		if(k < 0)
			return 1;
		if(k == 0)
			break;
		in.append(buf, k);
		if(in.size() > glb::MAX_FILE)
			return 1;
	}
	glb::Out o;
	o.error = glb::sanitize(std::move(in), (uint32_t)strtoul(max_tris, nullptr, 10),
			o.file);
	std::ostringstream os(std::ios::binary);
	{
		cereal::PortableBinaryOutputArchive ar(os);
		ar(o);
	}
	const std::string b = os.str();
	for(size_t at = 0; at < b.size();){
		const ssize_t k = write(1, b.data() + at, b.size() - at);
		if(k <= 0)
			return 1;
		at += k;
	}
	return 0;
}
#else
int fp_glb_child(const char*)
{
	return 1;
}
#endif
