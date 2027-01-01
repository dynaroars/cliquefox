.PHONY: test
test:
	cargo test --locked --target-dir target
	cargo build --locked --release --target-dir target
	CLIQUEFOX_BINARY=target/release/cliquefox python3 ../cliquefox/test_cliquefox.py
