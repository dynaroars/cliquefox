CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra
src = ../../cliquefox
lib = target/release/libantfox.a
.PHONY: all test
all: baseline antfox

baseline: Makefile
	mkdir -p target/reference
	git show e233438:cliquefox/cliquefox.cpp > target/reference/cliquefox.cpp
	git show e233438:cliquefox/parallel.hpp > target/reference/parallel.hpp
	$(CXX) $(CXXFLAGS) -pthread target/reference/cliquefox.cpp -o $@

$(lib): src/lib.rs Cargo.toml Cargo.lock
	cargo build --release --locked --offline

antfox: $(src)/cliquefox.cpp $(src)/parallel.hpp colony.hpp $(lib) Makefile
	$(CXX) $(CXXFLAGS) -pthread -DANTFOX $< $(lib) -ldl -o $@
