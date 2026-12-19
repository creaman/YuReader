#include <CoreServices/CoreServices.h>
#include <stdio.h>

// Finder's backgroundImageAlias field requires a classic Alias record.
int main(int argc, char **argv) {
    FSRef ref;
    AliasHandle alias = NULL;
    if (argc != 2 || FSPathMakeRef((const UInt8 *)argv[1], &ref, NULL) ||
        FSNewAlias(NULL, &ref, &alias)) return 1;
    size_t length = GetHandleSize((Handle)alias);
    // Omit tag 20, the backing disk image alias containing the build machine path.
    unsigned char *p = (unsigned char *)*alias;
    if (length < 154 || p[6] || p[7] != 2) return 1;
    size_t offset = 150;
    while (offset + 4 <= length) {
        unsigned tag = p[offset] * 256 + p[offset + 1];
        unsigned size = p[offset + 2] * 256 + p[offset + 3];
        if (tag == 20 || tag == 0xffff) break;
        offset += 4 + size + (size & 1);
    }
    length = offset + 4;
    if (length > (size_t)GetHandleSize((Handle)alias)) return 1;
    p[4] = length >> 8;
    p[5] = length;
    p[offset] = p[offset + 1] = 0xff;
    p[offset + 2] = p[offset + 3] = 0;
    size_t written = fwrite(p, 1, length, stdout);
    DisposeHandle((Handle)alias);
    return written == length ? 0 : 1;
}
