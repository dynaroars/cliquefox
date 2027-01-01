CXXFLAGS = -O3 -march=native -std=c++17 -pthread -Wall -Wextra
src = ../../cliquefox
all: baseline random online context
random: CXXFLAGS += -DPOLICY=1
online: CXXFLAGS += -DPOLICY=2
context: CXXFLAGS += -DPOLICY=3
baseline random online context: $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) $< -o $@
