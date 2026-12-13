#include "Vlogic_dash_player.h"

#include <windows.h>

#include <array>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <memory>

namespace {

constexpr int width = 640;
constexpr int height = 480;
constexpr UINT_PTR frame_timer = 1;
using Clock = std::chrono::steady_clock;
constexpr auto frame_period = std::chrono::nanoseconds{16'666'667};

class Player {
public:
    VerilatedContext context;
    Vlogic_dash_player rtl{configure(context)};
    std::array<std::uint32_t, width * height> pixels{};
    bool action_held = false;
    bool action_press = false;
    bool restart_press = false;
    bool endless_press = false;
    Clock::time_point next_frame = Clock::now() + frame_period;

    Player() {
        rtl.rst = 1;
        tick();
        rtl.rst = 0;
    }

    void advance() {
        rtl.action_held = action_held;
        rtl.action_press = action_press;
        rtl.restart_press = restart_press;
        rtl.endless_press = endless_press;
        rtl.frame_tick = 1;
        tick();

        // The renderer will clock through the pixels next. End the press pulses here.
        rtl.frame_tick = 0;
        rtl.action_press = 0;
        rtl.restart_press = 0;
        rtl.endless_press = 0;
        action_press = false;
        restart_press = false;
        endless_press = false;
    }

    void draw() {
        for (int y = 0; y < height; ++y) {
            rtl.y = y;
            for (int x = 0; x < width; ++x) {
                rtl.x = x;
                tick();
                pixels[y * width + x] = rtl.rgb;
            }
        }
    }

    void clear_keys() {
        action_held = false;
        action_press = false;
        restart_press = false;
        endless_press = false;
    }

private:
    static VerilatedContext* configure(VerilatedContext& context) {
        context.threads(1);
        return &context;
    }

    void tick() {
        rtl.clk = 0;
        rtl.eval();
        context.timeInc(1);
        rtl.clk = 1;
        rtl.eval();
        context.timeInc(1);
    }
};

void paint(HWND window, const Player& player) {
    PAINTSTRUCT paint_info{};
    HDC dc = BeginPaint(window, &paint_info);
    RECT client{};
    GetClientRect(window, &client);
    PatBlt(dc, 0, 0, client.right, client.bottom, BLACKNESS);

    int draw_width = client.right;
    int draw_height = draw_width * height / width;
    if (draw_height > client.bottom) {
        draw_height = client.bottom;
        draw_width = draw_height * width / height;
    }

    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    SetStretchBltMode(dc, COLORONCOLOR);
    StretchDIBits(dc, (client.right - draw_width) / 2, (client.bottom - draw_height) / 2,
                  draw_width, draw_height, 0, 0, width, height, player.pixels.data(),
                  &info, DIB_RGB_COLORS, SRCCOPY);
    EndPaint(window, &paint_info);
}

LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM key, LPARAM param) {
    if (message == WM_NCCREATE) {
        const auto* create = reinterpret_cast<const CREATESTRUCTW*>(param);
        SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }

    auto* player = reinterpret_cast<Player*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (player == nullptr) return DefWindowProcW(window, message, key, param);

    switch (message) {
    case WM_KEYDOWN:
        if (key == VK_SPACE) {
            if (!player->action_held) player->action_press = true;
            player->action_held = true;
            return 0;
        }
        if (key == VK_RETURN) {
            if (!(param & (1L << 30))) player->restart_press = true;
            return 0;
        }
        if (key == 'E') {
            if (!(param & (1L << 30))) player->endless_press = true;
            return 0;
        }
        break;
    case WM_KEYUP:
        if (key == VK_SPACE) {
            player->action_held = false;
            return 0;
        }
        break;
    case WM_KILLFOCUS:
        player->clear_keys();
        break;
    case WM_TIMER: {
        const auto now = Clock::now();
        if (GetFocus() != window || IsIconic(window)) {
            player->next_frame = now + frame_period;
            return 0;
        }
        if (now < player->next_frame) return 0;

        // Keep physics at 60 Hz even when Windows delivers a timer event late.
        int steps = 0;
        while (player->next_frame <= now && steps < 4) {
            player->advance();
            player->next_frame += frame_period;
            ++steps;
        }
        if (player->next_frame <= now) player->next_frame = now + frame_period;
        player->draw();
        InvalidateRect(window, nullptr, FALSE);
        return 0;
    }
    case WM_PAINT:
        paint(window, *player);
        return 0;
    case WM_ERASEBKGND:
        return 1;
    case WM_DESTROY:
        KillTimer(window, frame_timer);
        PostQuitMessage(0);
        return 0;
    }

    return DefWindowProcW(window, message, key, param);
}

int check_player(Player& player) {
    constexpr int ready = 0, play = 1, crash = 2;
    constexpr int title_panel_pixel = 182 * width + 100;
    player.draw();
    if (player.rtl.state != ready || player.pixels[title_panel_pixel] != 0x121c32) return 1;

    player.restart_press = true;
    player.advance();
    player.draw();
    if (player.rtl.state != play || player.rtl.endless ||
        player.pixels[title_panel_pixel] != 0x10182e) return 2;

    const auto ground_y = player.rtl.player_y;
    player.action_held = true;
    player.action_press = true;
    player.advance();
    if (player.rtl.player_y >= ground_y) return 3;

    player.clear_keys();
    for (int frame = 0; frame < 120; ++frame) player.advance();
    if (player.rtl.state != crash) return 4;
    player.restart_press = true;
    player.advance();
    if (player.rtl.state != play || player.rtl.player_y != ground_y) return 5;

    player.endless_press = true;
    player.advance();
    player.draw();
    if (player.rtl.state != play || !player.rtl.endless ||
        player.pixels[title_panel_pixel] != 0x10182e) return 6;

    player.restart_press = true;
    player.advance();
    if (player.rtl.state != play || player.rtl.endless || player.rtl.player_y != ground_y) return 7;

    return 0;
}

} // namespace

int main(int argc, char** argv) {
    // The frame buffer lives on the heap, alongside the Verilated model.
    auto player = std::make_unique<Player>();
    if (argc == 2 && std::strcmp(argv[1], "--check") == 0) return check_player(*player);

    const HINSTANCE instance = GetModuleHandleW(nullptr);
    constexpr wchar_t class_name[] = L"LogicDashPlayer";
    WNDCLASSW wc{};
    wc.lpfnWndProc = window_proc;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = class_name;
    if (!RegisterClassW(&wc)) return 1;

    RECT rect{0, 0, width, height};
    AdjustWindowRect(&rect, WS_OVERLAPPEDWINDOW, FALSE);
    HWND window = CreateWindowExW(0, class_name, L"Logic Dash | Enter: Classic | E: Endless | Space: Action",
                                 WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
                                 rect.right - rect.left, rect.bottom - rect.top,
                                 nullptr, nullptr, instance, player.get());
    if (!window) return 1;

    player->draw();
    ShowWindow(window, SW_SHOWDEFAULT);
    if (!SetTimer(window, frame_timer, 10, nullptr)) {
        DestroyWindow(window);
        return 1;
    }

    MSG message{};
    int result;
    while ((result = GetMessageW(&message, nullptr, 0, 0)) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    return result < 0 ? 1 : static_cast<int>(message.wParam);
}
