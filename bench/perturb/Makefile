CXXFLAGS = -O3 -march=native -std=c++17 -pthread -Wall -Wextra
src = ../../cliquefox
all: baseline random online
random: CXXFLAGS += -DPOLICY=1
online: CXXFLAGS += -DPOLICY=2
baseline random online: $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) $< -o $@
