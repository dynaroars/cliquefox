CXXFLAGS = -O3 -march=native -std=c++17 -pthread -Wall -Wextra
src = ../../cliquefox
all: baseline random online context offline
random: CXXFLAGS += -DPOLICY=1
online: CXXFLAGS += -DPOLICY=2
context: CXXFLAGS += -DPOLICY=3
baseline random online context offline: $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) $< -o $@
train: train.cpp $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) $< -o $@
offline: CXXFLAGS += -DPOLICY=4
offline: actions.hpp
actions.hpp: training.csv
	awk -F, 'NR>1 {print $$6 ","}' $< >$@

.PHONY: test
test: test_policy test_period
	./test_policy
	./test_period

test_policy: test_policy.cpp $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) $< -o $@

.PHONY: sweep
sweep: baseline random every8 every32 every128 every512
every%: $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) -DPOLICY=6 -DPERIOD=$* $< -o $@

test_period: test_policy.cpp $(src)/cliquefox.cpp $(src)/parallel.hpp policy.hpp
	$(CXX) $(CXXFLAGS) -DPERIOD=32 $< -o $@
