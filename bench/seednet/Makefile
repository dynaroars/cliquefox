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

.PHONY: evaluate-repairs
evaluate-repairs: baseline plateau repairnet pair
repairnet pair: CXXFLAGS += -DSEEDNET -DSTALLED -DREPAIR_NET
pair: CXXFLAGS += -DPAIR_CONTROL
repairnet: policy/model.hpp
repairnet pair: $(src)/cliquefox.cpp $(src)/parallel.hpp seednet.hpp weights.hpp policy/features.hpp
	$(CXX) $(CXXFLAGS) -pthread $(src)/cliquefox.cpp -o $@
policy/model.hpp: policy/export.py policy/repair.pt
	cd policy && $(PYTHON) export.py > model.tmp && mv model.tmp model.hpp

.PHONY: test-policy
test-policy: policy/test_model
	./policy/test_model < policy/parity.csv

policy/test_model: policy/test_model.cpp $(src)/cliquefox.cpp $(src)/parallel.hpp seednet.hpp weights.hpp policy/features.hpp policy/model.hpp
	$(CXX) $(CXXFLAGS) -pthread $< -o $@

.PHONY: fixed
fixed: policy/fixed-baseline policy/fixed-repairnet
policy/fixed-repairnet: CXXFLAGS += -DSEEDNET -DSTALLED -DREPAIR_NET
policy/fixed-repairnet: weights.hpp policy/model.hpp policy/features.hpp seednet.hpp
policy/fixed-baseline policy/fixed-repairnet: $(src)/cliquefox.cpp $(src)/parallel.hpp Makefile
	$(CXX) $(CXXFLAGS) -DREPAIR_LIMIT=1000000 -pthread $(src)/cliquefox.cpp -o $@
