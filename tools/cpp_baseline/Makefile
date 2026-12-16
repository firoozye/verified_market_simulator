# tools/cpp_baseline/Makefile
CXX ?= g++
CXXFLAGS ?= -O3 -std=c++20 -Wall -Wextra -march=native

TARGET = cpp_matching_engine
SRC = cpp_matching_engine.cpp

all: $(TARGET)

$(TARGET): $(SRC)
	$(CXX) $(CXXFLAGS) -o $(TARGET) $(SRC)

run: $(TARGET)
	./$(TARGET) ../../data/output_dense.bin

clean:
	rm -f $(TARGET)

.PHONY: all run clean
