// Metal objects behind C functions.
//
// The Metal backend is C#, and C# cannot hold an id<MTLLibrary> in a field that
// a C API can pass around. So the libraries live in a table here and C# carries
// an index. This file is the only Objective-C in the backend.
//
// Two jobs:
//   1. compile Metal source into a library, once, at the prewarm;
//   2. keep those libraries in a binary archive, so the second start loads them
//      from disk instead of compiling.
//
// Build: add to the MeloNX framework target. Links Metal.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static id<MTLDevice> g_device = nil;
static NSMutableArray<id<MTLLibrary>> *g_libraries = nil;
static NSMutableDictionary<NSString *, NSNumber *> *g_index = nil;
static id<MTLBinaryArchive> g_archive = nil;
static NSString *g_archive_path = nil;

static dispatch_once_t g_once;

static void peachy_metal_setup(void)
{
    dispatch_once(&g_once, ^{
        g_device = MTLCreateSystemDefaultDevice();
        g_libraries = [NSMutableArray array];
        g_index = [NSMutableDictionary dictionary];
    });
}

// Points the archive at a file in the app's cache folder. Call once at start.
int peachy_metal_open_archive(const char *path)
{
    peachy_metal_setup();

    if (g_device == nil) {
        return -1;
    }

    g_archive_path = path ? [NSString stringWithUTF8String:path] : nil;
    if (g_archive_path == nil) {
        return -1;
    }

    // A missing file is not an error: the first run creates it.
    if (![[NSFileManager defaultManager] fileExistsAtPath:g_archive_path]) {
        return 0;
    }

    MTLBinaryArchiveDescriptor *descriptor = [[MTLBinaryArchiveDescriptor alloc] init];
    descriptor.url = [NSURL fileURLWithPath:g_archive_path];

    NSError *error = nil;
    g_archive = [g_device newBinaryArchiveWithDescriptor:descriptor error:&error];
    return g_archive ? 0 : -1;
}

// Saves the archive. Call when the game stops.
int peachy_metal_save_archive(void)
{
    if (g_archive == nil || g_archive_path == nil) {
        return 0;
    }

    NSError *error = nil;
    BOOL saved = [g_archive serializeToURL:[NSURL fileURLWithPath:g_archive_path] error:&error];
    return saved ? 0 : -1;
}

// Compiles one Metal source and keeps the library. Returns 0 on success and an
// index the pipeline builder passes back to peachy_metal_library.
int peachy_metal_compile(const char *label, const char *source, char **out_error)
{
    peachy_metal_setup();

    if (out_error != NULL) {
        *out_error = NULL;
    }

    if (g_device == nil || source == NULL) {
        if (out_error != NULL) {
            *out_error = strdup("no Metal device");
        }
        return -1;
    }

    NSString *text = [NSString stringWithUTF8String:source];
    MTLCompileOptions *options = [[MTLCompileOptions alloc] init];
    options.languageVersion = MTLLanguageVersion3_1;

    NSError *error = nil;
    id<MTLLibrary> library = [g_device newLibraryWithSource:text options:options error:&error];

    if (library == nil) {
        if (out_error != NULL) {
            *out_error = strdup(error.localizedDescription.UTF8String ?: "compile failed");
        }
        return -1;
    }

    [g_libraries addObject:library];
    if (label != NULL) {
        g_index[[NSString stringWithUTF8String:label]] = @(g_libraries.count - 1);
    }

    // Add this library to the archive the next time a pipeline uses it, so a
    // later start loads it from disk.
    if (g_archive != nil) {
        NSError *archiveError = nil;
        [g_archive addBinaryEntry:library.binaryData error:&archiveError];
    }

    return (int)(g_libraries.count - 1);
}

int peachy_metal_library_count(void)
{
    peachy_metal_setup();
    return (int)g_libraries.count;
}

// The pipeline builder calls this with the index peachy_metal_compile returned.
void *peachy_metal_library(int index)
{
    peachy_metal_setup();

    if (index < 0 || index >= (int)g_libraries.count) {
        return NULL;
    }

    return (__bridge void *)g_libraries[(NSUInteger)index];
}

void *peachy_metal_library_by_label(const char *label)
{
    peachy_metal_setup();

    if (label == NULL) {
        return NULL;
    }

    NSNumber *index = g_index[[NSString stringWithUTF8String:label]];
    return index ? peachy_metal_library(index.intValue) : NULL;
}

void *peachy_metal_device(void)
{
    peachy_metal_setup();
    return (__bridge void *)g_device;
}
