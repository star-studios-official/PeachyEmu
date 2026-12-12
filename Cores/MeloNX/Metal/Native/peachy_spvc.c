// SPIRV-Cross behind one C function.
//
// The Metal backend calls this to turn a SPIR-V module into Metal Shading
// Language on the device. Keeping the whole SPIRV-Cross ABI in this file means
// the C# side has one P/Invoke to match, not a hundred enum values to keep in
// step with the library.
//
// Build: link SPIRV-Cross (spirv-cross-c, the C API) and compile this file.
// Same library, same idea, as iBuilder's app/c/spvc_cli.c.

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <spirv_cross_c.h>

// MSL 2.1: argument buffers, which the replay layer uses for bindings.
#define PEACHY_MSL_VERSION 20100

static char *copy_string(const char *text)
{
    if (text == NULL) {
        return NULL;
    }
    size_t length = strlen(text);
    char *copy = (char *)malloc(length + 1);
    if (copy != NULL) {
        memcpy(copy, text, length + 1);
    }
    return copy;
}

// Returns 0 on success. On success *out_source is a malloc'ed string the caller
// frees with peachy_spvc_free. On failure *out_error is a malloc'ed reason.
int peachy_spvc_translate(const uint8_t *words,
                          size_t word_count,
                          char **out_source,
                          char **out_reflection,
                          char **out_error)
{
    if (out_source == NULL || out_reflection == NULL || out_error == NULL) {
        return -1;
    }

    *out_source = NULL;
    *out_reflection = NULL;
    *out_error = NULL;

    if (words == NULL || word_count == 0) {
        *out_error = copy_string("no SPIR-V words");
        return -1;
    }

    spvc_context context = NULL;
    if (spvc_context_create(&context) != SPVC_SUCCESS) {
        *out_error = copy_string("spvc_context_create failed");
        return -1;
    }

    spvc_parsed_ir ir = NULL;
    spvc_result result = spvc_context_parse_spirv(
        context, (const spvc_uint *)words, word_count, &ir);

    if (result != SPVC_SUCCESS) {
        *out_error = copy_string(spvc_context_get_last_error_string(context));
        spvc_context_destroy(context);
        return -1;
    }

    spvc_compiler compiler = NULL;
    result = spvc_context_create_compiler(
        context, SPVC_BACKEND_MSL, ir, SPVC_CAPTURE_MODE_TAKE_OWNERSHIP, &compiler);

    if (result != SPVC_SUCCESS) {
        *out_error = copy_string(spvc_context_get_last_error_string(context));
        spvc_context_destroy(context);
        return -1;
    }

    spvc_compiler_options options = NULL;
    if (spvc_compiler_create_compiler_options(compiler, &options) == SPVC_SUCCESS) {
        spvc_compiler_options_set_uint(options, SPVC_COMPILER_OPTION_MSL_VERSION, PEACHY_MSL_VERSION);
        // The replay layer binds through one argument buffer per pipeline.
        spvc_compiler_options_set_bool(options, SPVC_COMPILER_OPTION_MSL_ARGUMENT_BUFFERS, SPVC_TRUE);
        // Ryujinx emits GLSL-style depth 0..1, the same as Metal.
        spvc_compiler_options_set_bool(options, SPVC_COMPILER_OPTION_MSL_INVERTED_Y, SPVC_FALSE);
        spvc_compiler_install_compiler_options(compiler, options);
    }

    const char *source = NULL;
    result = spvc_compiler_compile(compiler, &source);

    if (result != SPVC_SUCCESS || source == NULL) {
        *out_error = copy_string(spvc_context_get_last_error_string(context));
        spvc_context_destroy(context);
        return -1;
    }

    // The source lives in the context, so copy it before the context dies.
    *out_source = copy_string(source);

    // Reflection is filled by the pipeline builder from the MSL, not here, so
    // an empty string is the expected answer.
    *out_reflection = copy_string("");

    spvc_context_destroy(context);

    if (*out_source == NULL) {
        *out_error = copy_string("out of memory");
        return -1;
    }

    return 0;
}

void peachy_spvc_free(char *text)
{
    free(text);
}
