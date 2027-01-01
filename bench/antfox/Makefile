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

test: antfox
	cargo test --offline --locked
	mkdir -p target/check
	cp $(src)/test_cliquefox.py target/check/
	cp antfox target/check/cliquefox
	for v in 1 2 3 4 5 6 7; do ANTFOX=$$v python3 target/check/test_cliquefox.py || exit 1; done
