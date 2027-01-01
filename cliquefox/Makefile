CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra

cliquefox: cliquefox.cpp parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -pthread $< -o $@

.PHONY: test
test: cliquefox
	python3 test_cliquefox.py
