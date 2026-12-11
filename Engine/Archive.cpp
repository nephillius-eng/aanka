#include "AankaEngine.h"

#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <sys/stat.h>

#if __has_include(<archive.h>) && __has_include(<archive_entry.h>)
#include <archive.h>
#include <archive_entry.h>
#else
// The macOS SDK ships the library and its linker stub without these headers.
extern "C" {
struct archive;
struct archive_entry;
archive *archive_read_new();
int archive_read_support_format_zip_seekable(archive *);
int archive_read_open_filename(archive *, const char *, size_t);
int archive_read_next_header(archive *, archive_entry **);
ssize_t archive_read_data(archive *, void *, size_t);
int archive_read_free(archive *);
archive *archive_write_new();
int archive_write_set_format_zip(archive *);
int archive_write_zip_set_compression_deflate(archive *);
int archive_write_open_filename(archive *, const char *);
int archive_write_header(archive *, archive_entry *);
ssize_t archive_write_data(archive *, const void *, size_t);
int archive_write_finish_entry(archive *);
int archive_write_close(archive *);
int archive_write_free(archive *);
archive_entry *archive_entry_new();
void archive_entry_free(archive_entry *);
const char *archive_entry_pathname(archive_entry *);
mode_t archive_entry_filetype(archive_entry *);
int archive_entry_is_encrypted(archive_entry *);
int64_t archive_entry_size(archive_entry *);
void archive_entry_set_pathname(archive_entry *, const char *);
void archive_entry_set_size(archive_entry *, int64_t);
void archive_entry_set_filetype(archive_entry *, unsigned int);
void archive_entry_set_perm(archive_entry *, mode_t);
}
#define ARCHIVE_OK 0
#define ARCHIVE_EOF 1
#define AE_IFREG S_IFREG
#endif

namespace {
bool is_member_name(const char *name) {
    if (!name || !*name || std::strchr(name, '/') || std::strchr(name, '\\')) return false;
    return std::strcmp(name, ".") != 0 && std::strcmp(name, "..") != 0;
}
}

void *aanka_archive_writer(const char *path) {
    if (!path) return nullptr;
    std::unique_ptr<archive, decltype(&archive_write_free)> writer(archive_write_new(), archive_write_free);
    if (!writer || archive_write_set_format_zip(writer.get()) != ARCHIVE_OK ||
        archive_write_zip_set_compression_deflate(writer.get()) != ARCHIVE_OK ||
        archive_write_open_filename(writer.get(),path) != ARCHIVE_OK) return nullptr;
    return writer.release();
}

bool aanka_archive_add(void *stream, const char *name, const void *bytes, size_t size) {
    auto *writer = static_cast<archive *>(stream);
    if (!writer || !is_member_name(name) || (size && !bytes) ||
        size > static_cast<size_t>(std::numeric_limits<int64_t>::max())) return false;
    std::unique_ptr<archive_entry, decltype(&archive_entry_free)> entry(archive_entry_new(), archive_entry_free);
    if (!entry) return false;
    archive_entry_set_pathname(entry.get(),name);
    archive_entry_set_size(entry.get(),static_cast<int64_t>(size));
    archive_entry_set_filetype(entry.get(),AE_IFREG);
    archive_entry_set_perm(entry.get(),0600);
    if (archive_write_header(writer,entry.get()) != ARCHIVE_OK) return false;
    auto *input = static_cast<const uint8_t *>(bytes);
    while (size) {
        const auto written = archive_write_data(writer,input,size);
        if (written <= 0 || static_cast<size_t>(written) > size) return false;
        input += written;
        size -= static_cast<size_t>(written);
    }
    return archive_write_finish_entry(writer) == ARCHIVE_OK;
}

bool aanka_archive_close(void *stream) {
    auto *writer = static_cast<archive *>(stream);
    if (!writer) return false;
    const auto result = archive_write_close(writer);
    const auto freed = archive_write_free(writer);
    return result == ARCHIVE_OK && freed == ARCHIVE_OK;
}

int32_t aanka_archive_read(const char *path, const char *name, size_t limit, void **bytes, size_t *size) {
    if (!bytes || !size) return AANKA_ARCHIVE_INVALID;
    *bytes = nullptr;
    *size = 0;
    if (!path || !is_member_name(name)) return AANKA_ARCHIVE_INVALID;
    std::unique_ptr<archive, decltype(&archive_read_free)> reader(archive_read_new(), archive_read_free);
    if (!reader || archive_read_support_format_zip_seekable(reader.get()) != ARCHIVE_OK ||
        archive_read_open_filename(reader.get(),path,64 * 1024) != ARCHIVE_OK) return AANKA_ARCHIVE_INVALID;
    std::unique_ptr<void, decltype(&std::free)> data(nullptr,std::free);
    archive_entry *entry = nullptr;
    size_t expected = 0;
    int code;
    while ((code = archive_read_next_header(reader.get(), &entry)) == ARCHIVE_OK) {
        const auto *filename = archive_entry_pathname(entry);
        if (!filename || std::strcmp(filename,name) != 0) continue;
        if (data || archive_entry_filetype(entry) != AE_IFREG || archive_entry_is_encrypted(entry)) {
            return AANKA_ARCHIVE_INVALID;
        }
        const auto uncompressed = archive_entry_size(entry);
        if (uncompressed < 0) return AANKA_ARCHIVE_INVALID;
        if (static_cast<uint64_t>(uncompressed) > limit) return AANKA_ARCHIVE_LIMIT;
        expected = static_cast<size_t>(uncompressed);
        data.reset(std::malloc(expected ? expected : 1));
        if (!data) return AANKA_ARCHIVE_LIMIT;
        size_t used = 0;
        while (used < expected) {
            const auto count = archive_read_data(reader.get(),static_cast<uint8_t *>(data.get()) + used,expected - used);
            if (count <= 0 || static_cast<size_t>(count) > expected - used) return AANKA_ARCHIVE_INVALID;
            used += static_cast<size_t>(count);
        }
        uint8_t extra;
        if (archive_read_data(reader.get(),&extra,1) != 0) return AANKA_ARCHIVE_INVALID;
    }
    if (code != ARCHIVE_EOF || !data) return AANKA_ARCHIVE_INVALID;
    *bytes = data.release();
    *size = expected;
    return AANKA_ARCHIVE_OK;
}

void aanka_archive_release(void *bytes) { std::free(bytes); }
