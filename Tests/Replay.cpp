#include "TrackerCore.h"

#include <algorithm>
#include <fstream>
#include <iostream>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 2) {
        std::cerr << "Usage: tracker-replay <fixture.txt>\n";
        return 2;
    }
    std::ifstream input(argv[1]);
    if (!input) return 2;

    STLock lock{};
    size_t ticks = 0;
    double now;
    while (input >> now) {
        double viewportWidth, viewportHeight;
        int mirror;
        size_t count;
        ptrdiff_t expected;
        if (!(input >> viewportWidth >> viewportHeight >> mirror >> count >> expected)
            || viewportWidth <= 0 || viewportHeight <= 0 || count > 100) return 2;
        std::vector<STFrame> frames(count);
        for (auto &frame : frames) {
            size_t samples;
            if (!(input >> frame.width >> frame.height >> frame.timestamp >> samples)
                || frame.width <= 0 || frame.height <= 0 || samples > ST_JOINT_COUNT
                || frame.width != frames.front().width || frame.height != frames.front().height) return 2;
            for (size_t i = 0; i < samples; ++i) {
                unsigned joint;
                STSample sample;
                if (!(input >> joint >> sample.x >> sample.y >> sample.confidence)
                    || joint >= ST_JOINT_COUNT) return 2;
                st_set_sample(&frame, joint, sample);
            }
        }
        const double imageWidth = frames.empty() ? viewportWidth : frames.front().width;
        const double imageHeight = frames.empty() ? viewportHeight : frames.front().height;
        const double scale = std::min(imageWidth / viewportWidth, imageHeight / viewportHeight);
        const double width = viewportWidth * scale / imageWidth;
        const double height = viewportHeight * scale / imageHeight;
        const STRegion crop{(1 - width) / 2, (1 - height) / 2, width, height};
        const STRegion interior{crop.x + width * 0.01, crop.y + height * 0.01, width * 0.98, height * 0.98};
        const unsigned required[] = {ST_SHOULDER, ST_HIP, ST_KNEE};
        const auto selected = st_select(&lock, frames.data(), frames.size(), required, 3, crop, interior, now);
        if (selected != expected) {
            std::cerr << "Tick " << now << ": expected " << expected << ", got " << selected << '\n';
            return 1;
        }
        ++ticks;
        input >> std::ws;
    }
    if (!input.eof() || ticks == 0) return 2;
    std::cout << ticks << " replay ticks matched\n";
}
