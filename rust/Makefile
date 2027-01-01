.PHONY: test
test:
	cargo test
	cargo build --release
	cp ../cliquefox/test_cliquefox.py target/release/
	python3 target/release/test_cliquefox.py
