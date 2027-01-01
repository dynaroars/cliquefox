CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra
PYTHON ?= python3
src = ../../cliquefox
.PHONY: all baseline
all: baseline guided probe control
baseline:
	mkdir -p reference
	git show e233438:cliquefox/cliquefox.cpp > reference/cliquefox.cpp
	git show e233438:cliquefox/parallel.hpp > reference/parallel.hpp
	$(CXX) $(CXXFLAGS) -pthread reference/cliquefox.cpp -o reference/cliquefox
weights.hpp: export.py seed-1600.pt train.py
	$(PYTHON) export.py > weights.tmp && mv weights.tmp $@
guided probe repair1 repair16 plateau degree: CXXFLAGS += -DSEEDNET
probe control: CXXFLAGS += -DSEED_PROBE
guided probe repair1 repair16 plateau degree: weights.hpp seednet.hpp
guided probe control repair1 repair16 plateau degree: $(src)/cliquefox.cpp $(src)/parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -pthread $(src)/cliquefox.cpp -o $@


.PHONY: repair
repair: baseline repair1 repair16
repair1: CXXFLAGS += -DREPAIR_PERIOD=1
repair16: CXXFLAGS += -DREPAIR_PERIOD=16

.PHONY: local
local: baseline repair16 plateau degree
plateau degree: CXXFLAGS += -DSTALLED
degree: CXXFLAGS += -DDEGREE_CONTROL

.PHONY: test-plateau
test-plateau: test_plateau
	./test_plateau

test_plateau: test_plateau.cpp $(src)/cliquefox.cpp $(src)/parallel.hpp seednet.hpp weights.hpp
	$(CXX) $(CXXFLAGS) -pthread $< -o $@
