#include <cstdio>
#include <exception>
#include <string>

// Build with Lac.cpp and -DSNAPSHADE_PACK_LAC. The application never writes models.
namespace snap::lac {
void packWeights(const std::string& source, const std::string& destination);
}

int main(int argc, char** argv) {
    if (argc != 3) {
        std::fputs("Usage: pack-lac <model.nb> <model.fp16>\n", stderr);
        return 2;
    }
    try {
        snap::lac::packWeights(argv[1], argv[2]);
        return 0;
    } catch (const std::exception&) {
        std::fputs("LAC parameter export failed. Verify inputs and output path.\n", stderr);
        return 1;
    }
}
