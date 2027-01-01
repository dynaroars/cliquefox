CXXFLAGS ?= -O3 -march=native -std=c++23 -Wall -Wextra
PYTHON ?= python3
src = ../../cliquefox
.PHONY: all baseline
all: baseline guided probe control
baseline:
	mkdir -p reference
	git show 6bdc4d8:cliquefox/cliquefox.cpp > reference/cliquefox.cpp
	git show 6bdc4d8:cliquefox/parallel.hpp > reference/parallel.hpp
	$(CXX) $(CXXFLAGS) -pthread reference/cliquefox.cpp -o reference/cliquefox
weights.hpp: export.py seed-1600.pt train.py
	$(PYTHON) export.py > weights.tmp && mv weights.tmp $@
guided probe repair1 repair16: CXXFLAGS += -DSEEDNET
probe control: CXXFLAGS += -DSEED_PROBE
guided probe repair1 repair16: weights.hpp seednet.hpp
guided probe control repair1 repair16: $(src)/cliquefox.cpp $(src)/parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -pthread $(src)/cliquefox.cpp -o $@


.PHONY: repair
repair: baseline repair1 repair16
repair1: CXXFLAGS += -DREPAIR_PERIOD=1
repair16: CXXFLAGS += -DREPAIR_PERIOD=16
