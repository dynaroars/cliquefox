CXXFLAGS ?= -O3 -march=native -std=c++17 -Wall -Wextra

cliquefox: cliquefox.cpp parallel.hpp
	$(CXX) $(CXXFLAGS) -pthread $< -o $@
