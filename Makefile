BINARY := bin/cal
SOURCE := Sources/main.swift

.PHONY: all clean install-link check

all: $(BINARY)

$(BINARY): $(SOURCE)
	@mkdir -p bin
	swiftc -O -o $(BINARY) $(SOURCE)

clean:
	rm -rf bin

check: $(BINARY)
	./$(BINARY) calendars >/dev/null && echo "ok: calendar access working"

install-link: $(BINARY)
	ln -sfn $(CURDIR) $(HOME)/.claude/skills/apple-calendar
	@echo "linked $(HOME)/.claude/skills/apple-calendar -> $(CURDIR)"
