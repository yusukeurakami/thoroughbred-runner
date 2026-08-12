.PHONY: build run check cpu-test dmg clean

build:
	./scripts/build.sh

run:
	./scripts/run.sh

check:
	./scripts/check.sh

cpu-test:
	./scripts/test-cpu-load.sh

dmg:
	./scripts/dmg.sh

clean:
	rm -rf build
