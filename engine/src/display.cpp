#include "common.h"
#include <d3dcompiler.h>
#include <wincodec.h>
#include <windowsx.h>
#include <d3d11_4.h>

namespace
{
struct View
{
    Engine *e;
    int iw = 0, ih = 0;
    float sx = 1, sy = 1;
};
LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    auto view = (View *)GetWindowLongPtr(h, GWLP_USERDATA);
    if (msg == WM_CREATE)
        SetWindowLongPtr(h, GWLP_USERDATA, (LONG_PTR)((CREATESTRUCT *)lp)->lpCreateParams);
    if (msg == WM_CLOSE)
    {
        ShowWindow(h, SW_HIDE);
        return 0;
    }
    if (msg == WM_SETCURSOR && view && !view->e->control)
    {
        SetCursor(nullptr);
        return TRUE;
    }
    if (msg == WM_LBUTTONDOWN && view && !view->e->control)
    {
        ReleaseCapture();
        SendMessage(h, WM_NCLBUTTONDOWN, HTCAPTION, lp);
        return 0;
    }
    if (view && view->iw && view->e->control &&
        (msg == WM_LBUTTONDOWN || msg == WM_LBUTTONUP || (msg == WM_MOUSEMOVE && (wp & MK_LBUTTON))))
    {
        RECT r{};
        GetClientRect(h, &r);
        auto pos = [](int x, int w, int n, float scale) {
            return std::clamp(int(((x / float(std::max(1, w)) - .5f) * scale + .5f) * n), 0, n - 1);
        };
        Bytes b(32);
        b[0] = 2;
        b[1] = msg == WM_LBUTTONDOWN ? 0 : msg == WM_LBUTTONUP ? 1 : 2;
        if (b[1] == 0)
            SetCapture(h);
        if (b[1] == 1)
            ReleaseCapture();
        std::fill(b.begin() + 2, b.begin() + 10, 255);
        auto put = [&](int at, unsigned n, int len) {
            while (len)
            {
                b[at + --len] = uint8_t(n);
                n >>= 8;
            }
        };
        put(10, pos(GET_X_LPARAM(lp), r.right, view->iw, view->sx), 4);
        put(14, pos(GET_Y_LPARAM(lp), r.bottom, view->ih, view->sy), 4);
        put(18, view->iw, 2);
        put(20, view->ih, 2);
        if (b[1] != 1)
        {
            put(22, 65535, 2);
            b[31] = 1;
        }
        if (b[1] != 2)
            b[27] = 1;
        view->e->sendControl(b);
        return 0;
    }
    return DefWindowProc(h, msg, wp, lp);
}
void savePNG(Engine &e, ID3D11Device *d, ID3D11DeviceContext *c, ID3D11Texture2D *t, const std::wstring &path)
{
    D3D11_TEXTURE2D_DESC desc{};
    t->GetDesc(&desc);
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    desc.MiscFlags = 0;
    ComPtr<ID3D11Texture2D> staging;
    hr(d->CreateTexture2D(&desc, nullptr, &staging));
    c->CopyResource(staging.Get(), t);
    D3D11_MAPPED_SUBRESOURCE m{};
    hr(c->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &m));
    Bytes pixels(m.RowPitch * desc.Height);
    memcpy(pixels.data(), m.pData, pixels.size());
    c->Unmap(staging.Get(), 0);
    e.pngWriter = std::jthread([&e, path, desc, m, pixels = std::move(pixels)]() mutable {
        if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)))
        {
            e.error = 5;
            return;
        }
        try
        {
            ComPtr<IWICImagingFactory> factory;
            hr(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory)));
            ComPtr<IWICStream> stream;
            hr(factory->CreateStream(&stream));
            hr(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE));
            ComPtr<IWICBitmapEncoder> png;
            hr(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &png));
            hr(png->Initialize(stream.Get(), WICBitmapEncoderNoCache));
            ComPtr<IWICBitmapFrameEncode> frame;
            hr(png->CreateNewFrame(&frame, nullptr));
            hr(frame->Initialize(nullptr));
            hr(frame->SetSize(desc.Width, desc.Height));
            auto fmt = GUID_WICPixelFormat32bppBGRA;
            hr(frame->SetPixelFormat(&fmt));
            hr(frame->WritePixels(desc.Height, m.RowPitch, UINT(pixels.size()), pixels.data()));
            hr(frame->Commit());
            hr(png->Commit());
        }
        catch (...)
        {
            e.error = 5;
        }
        CoUninitialize();
    });
}
struct Surface
{
    ComPtr<ID3D11Device> d;
    ComPtr<ID3D11DeviceContext> c;
    ComPtr<IDXGISwapChain> chain;
    ComPtr<ID3D11Texture2D> texture, back;
    ComPtr<ID3D11ShaderResourceView> y, uv;
    ComPtr<ID3D11RenderTargetView> target;
    ComPtr<ID3D11PixelShader> ps;
    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11Buffer> constants;
    ComPtr<ID3D11SamplerState> sampler;
    int tw = 0, th = 0;
    DXGI_FORMAT format = DXGI_FORMAT_UNKNOWN;
    void init(HWND h, const std::filesystem::path &shader)
    {
        DXGI_SWAP_CHAIN_DESC swap{};
        swap.BufferCount = 2;
        swap.BufferDesc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        swap.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        swap.OutputWindow = h;
        swap.Windowed = TRUE;
        swap.SampleDesc.Count = 1;
        swap.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
        auto create = [&](D3D_DRIVER_TYPE kind) {
            return D3D11CreateDeviceAndSwapChain(nullptr, kind, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                                 nullptr, 0, D3D11_SDK_VERSION, &swap, &chain, &d, nullptr,
                                                 &c);
        };
        if (FAILED(create(D3D_DRIVER_TYPE_HARDWARE)))
            hr(create(D3D_DRIVER_TYPE_WARP));
        ComPtr<ID3D11Multithread> mt;
        if (SUCCEEDED(c.As(&mt)))
            mt->SetMultithreadProtected(TRUE);
        auto compile = [&](const char *entry, const char *profile) {
            ComPtr<ID3DBlob> code, log;
            hr(D3DCompileFromFile(shader.c_str(), nullptr, nullptr, entry, profile,
                                  D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &log));
            return code;
        };
        auto v = compile("vs", "vs_5_0"), p = compile("ps", "ps_5_0");
        hr(d->CreateVertexShader(v->GetBufferPointer(), v->GetBufferSize(), nullptr, &vs));
        hr(d->CreatePixelShader(p->GetBufferPointer(), p->GetBufferSize(), nullptr, &ps));
        D3D11_BUFFER_DESC buf{};
        buf.ByteWidth = 64;
        buf.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        hr(d->CreateBuffer(&buf, nullptr, &constants));
        D3D11_SAMPLER_DESC s{};
        s.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        s.AddressU = s.AddressV = s.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        s.MaxLOD = D3D11_FLOAT32_MAX;
        s.ComparisonFunc = D3D11_COMPARISON_NEVER;
        hr(d->CreateSamplerState(&s, &sampler));
        resize();
    }
    void resize()
    {
        c->OMSetRenderTargets(0, nullptr, nullptr);
        target.Reset();
        back.Reset();
        hr(chain->ResizeBuffers(0, 0, 0, DXGI_FORMAT_UNKNOWN, 0));
        hr(chain->GetBuffer(0, IID_PPV_ARGS(&back)));
        hr(d->CreateRenderTargetView(back.Get(), nullptr, &target));
    }
    void upload(AVFrame *f)
    {
        auto src = f->format == AV_PIX_FMT_D3D11 ? reinterpret_cast<ID3D11Texture2D *>(f->data[0]) : nullptr;
        D3D11_TEXTURE2D_DESC a{};
        if (src)
            src->GetDesc(&a);
        else
        {
            a.Width = (f->width + 1) & ~1;
            a.Height = (f->height + 1) & ~1;
            a.Format = DXGI_FORMAT_NV12;
        }
        if (int(a.Width) != tw || int(a.Height) != th || format != a.Format)
        {
            tw = a.Width;
            th = a.Height;
            format = a.Format;
            D3D11_TEXTURE2D_DESC z{};
            z.Width = tw;
            z.Height = th;
            z.Format = format;
            z.ArraySize = z.SampleDesc.Count = z.MipLevels = 1;
            z.BindFlags = D3D11_BIND_SHADER_RESOURCE;
            hr(d->CreateTexture2D(&z, nullptr, texture.ReleaseAndGetAddressOf()));
            D3D11_SHADER_RESOURCE_VIEW_DESC desc{};
            desc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
            desc.Texture2D.MipLevels = 1;
            desc.Format = format == DXGI_FORMAT_NV12 ? DXGI_FORMAT_R8_UNORM : DXGI_FORMAT_R16_UNORM;
            hr(d->CreateShaderResourceView(texture.Get(), &desc, y.ReleaseAndGetAddressOf()));
            desc.Format = format == DXGI_FORMAT_NV12 ? DXGI_FORMAT_R8G8_UNORM : DXGI_FORMAT_R16G16_UNORM;
            hr(d->CreateShaderResourceView(texture.Get(), &desc, uv.ReleaseAndGetAddressOf()));
        }
        if (src)
            c->CopySubresourceRegion(texture.Get(), 0, 0, 0, 0, src, UINT(uintptr_t(f->data[1])), nullptr);
        else
        {
            Bytes pixels(tw * th * 3 / 2 + 64);
            uint8_t *planes[4] = {pixels.data(), pixels.data() + tw * th};
            int stride[4] = {tw, tw};
            auto sw = sws_getContext(f->width, f->height, AVPixelFormat(f->format), tw, th, AV_PIX_FMT_NV12,
                                     SWS_FAST_BILINEAR, nullptr, nullptr, nullptr);
            check(sw != nullptr);
            sws_scale(sw, f->data, f->linesize, 0, f->height, planes, stride);
            sws_freeContext(sw);
            c->UpdateSubresource(texture.Get(), 0, nullptr, pixels.data(), tw, 0);
        }
    }
    void draw(ID3D11RenderTargetView *r, int w, int h, const View &view, const FilterParams &filter)
    {
        D3D11_VIEWPORT vp{0, 0, float(w), float(h), 0, 1};
        c->RSSetViewports(1, &vp);
        float params[16] = {filter.vibrance,   filter.shadows, filter.sharpen,      filter.contrast,
                            filter.brightness, filter.gamma,   filter.warmth,       0,
                            view.sx,           view.sy,        float(view.iw) / tw, float(view.ih) / th,
                            1.f / tw,          1.f / th};
        c->UpdateSubresource(constants.Get(), 0, nullptr, params, 0, 0);
        c->OMSetRenderTargets(1, &r, nullptr);
        c->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        c->VSSetShader(vs.Get(), nullptr, 0);
        c->PSSetShader(ps.Get(), nullptr, 0);
        ID3D11ShaderResourceView *textures[] = {y.Get(), uv.Get()};
        c->PSSetShaderResources(0, 2, textures);
        c->PSSetSamplers(0, 1, sampler.GetAddressOf());
        c->PSSetConstantBuffers(0, 1, constants.GetAddressOf());
        c->Draw(3, 0);
        ID3D11ShaderResourceView *empty[2]{};
        c->PSSetShaderResources(0, 2, empty);
    }
};
} // namespace
void Engine::window(std::wstring title, int w, int h, bool borderless)
{
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    HWND win = nullptr;
    try
    {
        HMODULE mod = nullptr;
        GetModuleHandleEx(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                              GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                          (LPCWSTR)&proc, &mod);
        wchar_t path[MAX_PATH];
        GetModuleFileName(mod, path, MAX_PATH);
        WNDCLASS wc{};
        wc.hInstance = mod;
        wc.lpszClassName = L"FlylinkGameplay";
        wc.lpfnWndProc = proc;
        wc.hIcon = LoadIcon(mod, MAKEINTRESOURCE(101));
        wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
        RegisterClass(&wc);
        View view{this};
        win = CreateWindowEx(0, wc.lpszClassName, title.c_str(), borderless ? WS_POPUP : WS_OVERLAPPEDWINDOW,
                             80, 80, w, h, nullptr, nullptr, mod, &view);
        check(win != nullptr);
        Surface surf;
        surf.init(win, std::filesystem::path(path).parent_path() / L"filter.hlsl");
        gpu = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
        if (gpu)
        {
            auto hw = (AVD3D11VADeviceContext *)((AVHWDeviceContext *)gpu->data)->hwctx;
            hw->device = surf.d.Get();
            hw->device->AddRef();
            if (av_hwdevice_ctx_init(gpu) < 0)
                av_buffer_unref(&gpu);
        }
        hwnd = win;
        int lastState = -2, lastMode = -1;
        int64_t drawn = 0;
        while (!quit)
        {
            MSG msg{};
            while (PeekMessage(&msg, nullptr, 0, 0, PM_REMOVE))
            {
                TranslateMessage(&msg);
                DispatchMessage(&msg);
            }
            std::shared_ptr<Frame> next;
            FilterParams p;
            std::wstring png;
            bool apply = true;
            {
                std::lock_guard g(lock);
                p = filter;
                while (!queue.empty() &&
                       due(queue.front()->f->pts) + std::max(0, -offset.load()) * 1000 <= now())
                {
                    next = queue.front();
                    queue.pop_front();
                }
                png.swap(shot);
                apply = filtered;
            }
            int st = state.load();
            int mode = canvas.load();
            if (next && st == 2)
            {
                auto f = next->f;
                surf.upload(f);
                if (view.iw != f->width || view.ih != f->height)
                    lastMode = -1;
                view.iw = f->width;
                view.ih = f->height;
                delay = int((now() - next->at) / 1000);
            }
            if (mode != lastMode)
            {
                lastMode = mode;
                int ww = w, hh = h;
                if (mode == 2 && view.iw)
                {
                    ww = view.iw;
                    hh = view.ih;
                }
                SetWindowPos(win, nullptr, 0, 0, ww, hh, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
                surf.resize();
            }
            if (!next && png.empty() && lastState == st && now() - drawn < 150000)
            {
                Sleep(2);
                continue;
            }
            lastState = st;
            drawn = now();
            if (st == 2 && view.iw && surf.texture)
            {
                RECT rect{};
                GetClientRect(win, &rect);
                float ratio = float(rect.right) * view.ih / float(rect.bottom * view.iw);
                view.sx = mode == 1 ? std::min(1.f, ratio) : std::max(1.f, ratio);
                view.sy = mode == 1 ? std::min(1.f, 1 / ratio) : std::max(1.f, 1 / ratio);
                if (!png.empty())
                {
                    try
                    {
                        D3D11_TEXTURE2D_DESC z{};
                        z.Width = view.iw;
                        z.Height = view.ih;
                        z.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
                        z.ArraySize = z.SampleDesc.Count = z.MipLevels = 1;
                        z.BindFlags = D3D11_BIND_RENDER_TARGET;
                        ComPtr<ID3D11Texture2D> tex;
                        ComPtr<ID3D11RenderTargetView> r;
                        hr(surf.d->CreateTexture2D(&z, nullptr, &tex));
                        hr(surf.d->CreateRenderTargetView(tex.Get(), nullptr, &r));
                        auto full = view;
                        full.sx = full.sy = 1;
                        surf.draw(r.Get(), view.iw, view.ih, full,
                                  apply ? p : FilterParams{0, 0, 0, 1, 0, 1, 0});
                        savePNG(*this, surf.d.Get(), surf.c.Get(), tex.Get(), png);
                    }
                    catch (...)
                    {
                        error = 5;
                    }
                }
                surf.draw(surf.target.Get(), rect.right, rect.bottom, view, p);
                if (next)
                    ++rendered;
            }
            else
            {
                if (st != 2)
                    view.iw = view.ih = 0;
                float bg[4] = {.008f, .014f, .026f, 1};
                surf.c->ClearRenderTargetView(surf.target.Get(), bg);
            }
            surf.chain->Present(0, 0);
            if (st != 2 || !view.iw)
            {
                HDC dc = GetDC(win);
                RECT area{};
                GetClientRect(win, &area);
                SetBkMode(dc, TRANSPARENT);
                SetTextColor(dc, RGB(165, 185, 220));
                DrawTextW(dc,
                          st == 0   ? L"Flylink Studio"
                          : st == 2 ? L"Audio only"
                                    : L"Reconnecting…",
                          -1, &area, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
                ReleaseDC(win, dc);
            }
        }
    }
    catch (...)
    {
        error = 6;
        quit = true;
    }
    hwnd = nullptr;
    if (win)
        DestroyWindow(win);
    CoUninitialize();
}
