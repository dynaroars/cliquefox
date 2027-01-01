CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra
RUSTFLAGS ?= -C target-cpu=native
export RUSTFLAGS

.PHONY: all cliquefox test reference test-reference
all: cliquefox

# Let Cargo track source files, toolchain and CPU flags.
cliquefox:
	cd ../rust && cargo build --locked --release --target-dir target
	cp -f ../rust/target/release/cliquefox $@

test: cliquefox
	cd ../rust && cargo test --locked --target-dir target
	CLIQUEFOX_BINARY=./cliquefox python3 test_cliquefox.py

# Preserve the C++ solver at e233438 as a separate reference executable.
reference: cliquefox-cpp

cliquefox-cpp: cliquefox.cpp parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -pthread $< -o $@

test-reference: reference
	CLIQUEFOX_BINARY=./cliquefox-cpp python3 test_cliquefox.py
