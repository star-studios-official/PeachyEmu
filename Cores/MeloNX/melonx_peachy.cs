// PeachyEmu bridge for MeloNX.
//
// Drop this file into iosemu/MeloNX/src/Ryujinx.Library/ (the project globs
// *.cs), then build with Cores/build-melonx-core.sh.
//
// Why a bridge exists: MeloNX's own entry point is
//   main_ryujinx_sdl(OptionsNative* options)
// and OptionsNative is a forty-field struct of pointers that the library frees
// itself. Building that by hand from Swift is fragile: one wrong bool offset is
// memory corruption. Here the struct is built in C#, where the compiler knows
// the layout, and Swift gets ten plain functions.
//
// Nothing upstream is changed. This file only calls the public entry points that
// already exist on Ryujinx.Library.Library.

using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace Ryujinx.Library
{
    public static unsafe class PeachyBridge
    {
        private static readonly object Gate = new();
        private static string _lastError = "";
        private static volatile bool _running;

        private static void SetError(string message)
        {
            _lastError = message ?? "";
        }

        private static byte* AllocUtf8(string value)
        {
            if (string.IsNullOrEmpty(value))
            {
                return null;
            }

            byte[] bytes = Encoding.UTF8.GetBytes(value);
            byte* buffer = (byte*)NativeMemory.Alloc((nuint)bytes.Length + 1);
            for (int i = 0; i < bytes.Length; i++)
            {
                buffer[i] = bytes[i];
            }
            buffer[bytes.Length] = 0;
            return buffer;
        }

        private static string FromUtf8(byte* value)
        {
            if (value == null)
            {
                return null;
            }

            int length = 0;
            while (value[length] != 0)
            {
                length++;
            }
            return Encoding.UTF8.GetString(value, length);
        }

        /// <summary>Sets up the app data folder and the virtual file system.</summary>
        [UnmanagedCallersOnly(EntryPoint = "melonx_initialize")]
        public static void Initialize()
        {
            try
            {
                Library.Initialize();
                SetError("");
            }
            catch (Exception e)
            {
                SetError("initialize: " + e.Message);
            }
        }

        /// <summary>Hands the CAMetalLayer that the core draws into to the window.</summary>
        [UnmanagedCallersOnly(EntryPoint = "melonx_set_layer")]
        public static void SetLayer(nuint layer, int width, int height)
        {
            try
            {
                Library.SetNativeWindow((nint)layer);
                // WindowBase.set_view_size is private to that class, so the size
                // arrives through the layer's bounds instead. A future patch can
                // make it internal and call it here.
                _ = width;
                _ = height;
            }
            catch (Exception e)
            {
                SetError("set_layer: " + e.Message);
            }
        }

        /// <summary>
        /// Copies the user's prod.keys where the core looks for it.
        /// Pass NULL when the keys are already in place.
        /// </summary>
        [UnmanagedCallersOnly(EntryPoint = "melonx_load_keys")]
        public static int LoadKeys(byte* path)
        {
            try
            {
                string source = FromUtf8(path);
                if (string.IsNullOrEmpty(source))
                {
                    Library.ReloadKeySet();
                    return 0;
                }

                if (!File.Exists(source))
                {
                    SetError("load_keys: no file at " + source);
                    return -1;
                }

                string system = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                    "system");
                Directory.CreateDirectory(system);
                File.Copy(source, Path.Combine(system, "prod.keys"), overwrite: true);

                Library.ReloadKeySet();
                return 0;
            }
            catch (Exception e)
            {
                SetError("load_keys: " + e.Message);
                return -1;
            }
        }

        /// <summary>Starts a game and returns when the core stops.</summary>
        [UnmanagedCallersOnly(EntryPoint = "melonx_start")]
        public static int Start(byte* gamePath, byte* dataDirectory, int docked, float renderScale)
        {
            lock (Gate)
            {
                if (_running)
                {
                    SetError("start: a game is already running");
                    return -1;
                }
            }

            try
            {
                string game = FromUtf8(gamePath);
                if (string.IsNullOrEmpty(game) || !File.Exists(game))
                {
                    SetError("start: no game at " + game);
                    return -1;
                }

                string dataDir = FromUtf8(dataDirectory);

                // MainExternal reads this struct and then frees it, including
                // every string, with NativeMemory.Free. Allocate to match.
                OptionsNative* options = (OptionsNative*)NativeMemory.AllocZeroed((nuint)sizeof(OptionsNative));

                options->BaseDataDir = AllocUtf8(dataDir);
                options->InputPath = AllocUtf8(game);
                options->DisplayId = 0;
                options->IsFullscreen = false;
                options->IsExclusiveFullscreen = false;
                options->ExclusiveFullscreenWidth = 1920;
                options->ExclusiveFullscreenHeight = 1080;

                // Host information: iOS has no desktop GPU to pick.
                options->MemoryEnt = true;

                // The two switch-1 modes the user chooses in the app.
                options->DisableDockedMode = docked == 0;
                options->ResScale = renderScale <= 0 ? 1.0f : renderScale;

                // Nothing on iOS is a keyboard or a mouse; input arrives through
                // set_gamepad_button_state and set_gamepad_stick_axis.
                options->EnableKeyboard = false;
                options->EnableMouse = false;
                options->OnScreenCorrespond = true;

                options->DisableVSync = false;
                options->VSyncMode = (int)VSyncMode.Switch;
                options->CustomVSyncInterval = 60;

                // Metal is reached through MoltenVK today. The value here is the
                // backend enum MeloNX adds for its own Metal path; Vulkan stays
                // the working default until that backend lands.
                options->GraphicsBackend = GraphicsBackend.Vulkan;
                options->EnableAsyncShaderCompilation = true;
                options->EnableHostMemoryBudgetTracking = true;

                options->ExpandRAM = true;
                options->IgnoreMissingServices = true;
                options->EnableInternetAccess = false;

                options->SystemLanguage = SystemLanguage.AmericanEnglish;
                options->SystemTimeZone = AllocUtf8("UTC");

                options->LoggingDisableStub = true;
                options->LoggingDisableGuest = true;

                _running = true;
                int status = Library.MainExternal(options);
                _running = false;

                if (status != 0)
                {
                    SetError("start: core returned " + status);
                }
                return status;
            }
            catch (Exception e)
            {
                _running = false;
                SetError("start: " + e.Message);
                return -1;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_stop")]
        public static void Stop()
        {
            try
            {
                Library.StopEmulation();
            }
            catch (Exception e)
            {
                SetError("stop: " + e.Message);
            }
            finally
            {
                _running = false;
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_pause")]
        public static void Pause(int paused)
        {
            try
            {
                Library.TogglePauseEmulation(paused != 0);
            }
            catch (Exception e)
            {
                SetError("pause: " + e.Message);
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_button")]
        public static void Button(int buttonId, int pressed)
        {
            try
            {
                Library.SetButtonState(IntPtr.Zero, buttonId, (byte)(pressed != 0 ? 1 : 0));
            }
            catch (Exception e)
            {
                SetError("button: " + e.Message);
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_stick")]
        public static void Stick(int stickId, float x, float y)
        {
            try
            {
                Library.SetStickAxis(IntPtr.Zero, stickId, x, y);
            }
            catch (Exception e)
            {
                SetError("stick: " + e.Message);
            }
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_is_running")]
        public static int IsRunning()
        {
            return _running ? 1 : 0;
        }

        [UnmanagedCallersOnly(EntryPoint = "melonx_last_error")]
        public static int LastError(byte* buffer, int length)
        {
            if (buffer == null || length <= 0)
            {
                return 0;
            }

            byte[] bytes = Encoding.UTF8.GetBytes(_lastError ?? "");
            int count = Math.Min(bytes.Length, length - 1);
            for (int i = 0; i < count; i++)
            {
                buffer[i] = bytes[i];
            }
            buffer[count] = 0;
            return count;
        }
    }
}
