#pragma once
#include "device/z80.h"
#include "PSG.hpp"
#include <array>
#include <deque>
#include <vector>

class Machine final : public cZ80 {
public:
    std::array<BYTE, 65536> memory{};
    // Normal keys use vector 02h; STOP and function keys use vector 14h.
    struct Key {
        BYTE code;
        BYTE vector;
        Key(BYTE value, BYTE interrupt = 2) : code(value), vector(interrupt) {}
    };
    std::deque<Key> keys;
    std::array<BYTE, 4096> font{};
    BYTE keyState = 0, joyState = 0;
    std::vector<BYTE> basic62, font62;
    BYTE crt = 6, css = 0;
    bool wide() const { return !basic62.empty() && !(crt & 2); }
    WORD page62() const { return (videoBase & 0x7fff) << 1; }
    WORD videoBase = 0xc000;
    void mount(std::vector<BYTE> bytes) {
        tape = std::move(bytes);
        position = 0;
        tapeDelay = 0;
    }
    std::vector<float> audio;
    static constexpr int masterClock = 3993600;
    void frame(int budget = masterClock / 60) {
        audio.clear();
        // Fixed-point frame budget keeps cassette and interrupt timing in sync.
        // Charge normal time again as soon as the tape motor stops.
        constexpr int tapeSpeed = 16;
        int elapsed = cycleRemainder;
        const int target = budget * tapeSpeed;
        while (elapsed < target) {
            bool loading = reading && motor;
            // Video owns the memory bus during the visible part of each
            // scanline. No instruction retires, but peripherals keep running.
            int wait = videoWaitCycles();
            int n = wait ? wait : Exec();
            linePhase += n * 262;
            if (linePhase >= rasterPeriod) {
                linePhase -= rasterPeriod;
                lineNumber = (lineNumber + 1) % 262;
            }
            int cost = loading ? n : n * tapeSpeed;
            elapsed += cost;
            // Scale the master clock budget
            // to audio time as well so a fast tape never queues excess PCM.
            sampleClock += cost * int64_t(SoundChip::sampleRate);
            constexpr int64_t samplePeriod = masterClock * tapeSpeed;
            while (sampleClock >= samplePeriod) {
                sampleClock -= samplePeriod;
                audio.push_back(chip.sample());
            }
            if (reading && motor && tapeDelay > 0) tapeDelay -= n;
            timerCycles += n;
            if (timerCycles >= 8192) {
                timerCycles -= 8192;
                timerPending = timerEnabled;
            }
        }
        cycleRemainder = elapsed - target;
    }
    const BYTE *screen() const {
        unsigned base = (unsigned(memory[0xfd91]) << 8) + 512;
        return memory.data() + (base <= 65024 ? base : 0);
    }
private:
    // 3,993,600 / 59.922 = 66,646.64 master cycles per raster.
    static constexpr int rasterPeriod = 66647;
    int linePhase = 0, lineNumber = 0, cycleRemainder = 0;
    bool crtEnabled = true;
    BYTE waitControl = 0xc0;
    int videoWaitCycles() const {
        if (!crtEnabled || lineNumber >= (wide() ? 200 : 192)) return 0;
        int totalDots = basic62.empty() ? 455 : 456;
        int activeDots = wide() ? 368 : (basic62.empty() ? 296 : 304);
        int end = rasterPeriod * activeDots / totalDots;
        return linePhase < end ? (end - linePhase + 261) / 262 : 0;
    }
    SoundChip chip;
    int64_t sampleClock = 0;
    std::vector<BYTE> tape;
    size_t position = 0;
    int tapeDelay = 0, byteCycles = 33333, timerCycles = 0;
    bool reading = false, motor = false, timerPending = false, timerEnabled = false;
    BYTE latch = 0, reg = 0;
    std::array<BYTE,16> psg{};
    BYTE banks[2] = {0x11,0xdd}, writeBank = 0x55;
    BYTE mapped(WORD a) const {
        if (basic62.empty()) return memory[a];
        unsigned bank = (banks[a >> 15] >> ((a & 0x4000) ? 4 : 0)) & 15;
        if (bank == 13) return memory[a];
        bool upper = a & 0x2000;
        if (bank == 1 || ((bank == 6 || bank == 10) && !upper) ||
            ((bank == 5 || bank == 9) && upper)) return basic62[a & 0x7fff];
        return 0xff;
    }
    BYTE Fetch(WORD a, int* cycles) override {
        if (cycles) *cycles += (waitControl >> 7);
        return mapped(a);
    }
    BYTE ReadMemNW(WORD a) override { return mapped(a); }
    BYTE ReadMem(WORD a) override {
        bool ram = basic62.empty() ? a >= 0x8000 :
            ((banks[a >> 15] >> ((a & 0x4000) ? 4 : 0)) & 15) == 13;
        mstate += (waitControl >> (ram ? 5 : 6)) & 1;
        if (!basic62.empty() && fontMapped && a >= 0x6000 && a < 0x8000 && font62.size()==8192) return font62[a & 8191];
        if (basic62.empty() && fontMapped && a >= 0x6000 && a < 0x8000) return font[a & 4095];
        return mapped(a);
    }
    void WriteMem(WORD a, BYTE v) override {
        mstate += (waitControl >> 5) & 1;
        if (basic62.empty() ? a >= 0x8000 : ((writeBank >> (2*(a>>14))) & 1)) memory[a] = v;
    }
    BYTE ReadIO(int p) override { switch (p & 255) {
        case 0xf0: return banks[0];
        case 0xf1: return banks[1];
        case 0xf2: return writeBank;
        case 0xf3: return basic62.empty() ? 0xff : waitControl & 0xe0;
        case 0x90: return latch;
        case 0xa2: return reg == 14 ? ((psg[15] & 64) ? BYTE(~joyState) : 0xff) : psg[reg];
        default: return 0xff;
        } }
    bool joystickReply = false;
    bool fontMapped = false;
    void WriteIO(int p, BYTE v) override {
        switch (p & 255) {
        case 0x90:
            if (v == 6) joystickReply = true;
            if (v == 0x19) { reading = true; tapeDelay = byteCycles; }
            if (v == 0x1a) reading = false;
            if (v == 0x1d || v == 0x1e) byteCycles = v == 0x1d ? 66667 : 33333;
            break;
        case 0x92:
            crtEnabled = v & 2;
            fontMapped = !(v & 4);
            break;
        case 0x93:
            if (v == 2 || v == 3) crtEnabled = v & 1;
            break;
        case 0xf3: if (!basic62.empty()) waitControl = v; break;
        case 0xf0: banks[0] = v; break;
        case 0xf1: banks[1] = v; break;
        case 0xf2: writeBank = v; break;
        case 0xc0: css = v; break;
        case 0xc1: crt = v; break;
        case 0xa0: reg = v & 15; break;
        case 0xa1:
            psg[reg] = v;
            if (reg < 14) chip.write(reg, v);
            break;
        case 0xb0:
            motor = v & 8;
            timerEnabled = !(v & 1);
            if (!timerEnabled) timerPending = false;
            videoBase = 0x8000 | (((~v & 4) | (v & 2)) << 12);
            break;
        }
        if ((p & 255) == 0x93 && (v == 4 || v == 5)) fontMapped = v == 4;
    }
    int GetIntrVector() override {
        if (joystickReply) { joystickReply = false; latch = keyState; return 0x16; }
        if (motor && reading && tapeDelay <= 0) {
            if (position == tape.size()) { reading = false; return 0x12; }
            latch = tape[position++];
            tapeDelay = byteCycles;
            return 8;
        }
        if (timerPending) { timerPending = false; return 6; }
        if (keys.empty()) return 0xff;
        auto key = keys.front();
        latch = key.code;
        keys.pop_front();
        return key.vector;
    }
    bool IsBUSREQ() override { return false; }
};
