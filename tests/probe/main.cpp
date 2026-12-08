#include "lua.h"
#include "lualib.h"
#include "Luau/Compiler.h"

#include <cstdio>
#include <cstdlib>
#include <string>

// dev probe: run one source file through the pinned 0.749 compiler and VM
static std::string readFile(const char* path)
{
    FILE* file = fopen(path, "rb");
    if (!file)
    {
        perror(path);
        exit(2);
    }

    std::string source;
    char buffer[4096];
    size_t count;
    while ((count = fread(buffer, 1, sizeof buffer, file)) > 0)
        source.append(buffer, count);

    fclose(file);
    return source;
}

int main(int argc, char** argv)
{
    if (argc < 2)
    {
        fprintf(stderr, "usage: probe <file> [optimization level]\n");
        return 2;
    }

    std::string source = readFile(argv[1]);

    Luau::CompileOptions options;
    options.optimizationLevel = argc > 2 ? atoi(argv[2]) : 0;
    options.debugLevel = 1;

    std::string bytecode = Luau::compile(source, options);

    lua_State* L = luaL_newstate();
    luaL_openlibs(L);

    int status = luau_load(L, argv[1], bytecode.data(), bytecode.size(), 0);
    if (status != 0)
    {
        size_t length = 0;
        const char* message = lua_tolstring(L, -1, &length);
        printf("LOADERR %.*s\n", (int)length, message);
        lua_close(L);
        return 0;
    }

    status = lua_pcall(L, 0, 0, 0);
    if (status != 0)
    {
        size_t length = 0;
        const char* message = lua_tolstring(L, -1, &length);
        printf("ERR %.*s\n", (int)length, message);
    }

    lua_close(L);
    return 0;
}
