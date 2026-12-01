#pragma once
#include "Machine.hpp"
#include <string>

// Type into the real mkII ROM monitor, waiting for each prompt. The monitor
// clears its input buffer between fields, so consecutive keys must be paced.
class MonitorBoot {
public:
    void start(char basicMode, char pageCount, std::string loadCommand, std::string monitorEntry = {}) {
        mode = basicMode;
        pages = pageCount;
        command = std::move(loadCommand);
        entry = std::move(monitorEntry);
        stage = 0;
        delay = 0;
        text.clear();
    }
    void tick(Machine& m) {
        if (m.basic62.empty() || (stage > 4 && text.empty())) return;
        if (delay) { --delay; return; }
        if (!text.empty()) {
            m.keys.emplace_back(text.front());
            text.erase(0,1);
            delay = 2;
            return;
        }
        const BYTE *vram = m.wide() ? m.memory.data() + m.page62() + 1024 : m.memory.data() + m.videoBase + 512;
        std::string screen((const char*)vram, m.wide() ? 800 : 512);
        const char *prompts[] = {"SELECT BASIC MODE","How Many Pages","Ok",
                                 entry.empty() ? "Ok" : "READY","READY"};
        auto position = screen.find(prompts[stage]);
        if (position == std::string::npos) return;
        if ((stage == 4 || (stage == 3 && entry.empty())) &&
            screen.find(prompts[stage],position+2)==std::string::npos) return;
        switch(stage++) {
        case 0: text=mode; break;
        case 1: text=std::string(1,pages)+"\r"; break;
        case 2: text=command+"\r"; break;
        case 3:
            if (entry.empty()) { text="RUN\r"; stage=5; }
            else text="R0\r";
            break;
        case 4: text="G"+entry+"\r"; break;
        }
    }
private:
    int stage=5, delay=0;
    char mode='5', pages='3';
    std::string command,entry,text;
};
