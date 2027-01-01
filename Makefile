CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra
RUSTFLAGS ?= -C target-cpu=native
export RUSTFLAGS

.PHONY: all test reference test-reference
all:
	cargo build --locked --release --target-dir target

test: all
	cargo test --locked --target-dir target
	python3 tests/test_cliquefox.py

# Preserve the C++ solver at e233438 as a separate reference executable.
reference: legacy/cliquefox/cliquefox-cpp

legacy/cliquefox/cliquefox-cpp: legacy/cliquefox/cliquefox.cpp legacy/cliquefox/parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -pthread $< -o $@

test-reference: reference
	CLIQUEFOX_BINARY=legacy/cliquefox/cliquefox-cpp python3 tests/test_cliquefox.py
