These tiny synthetic MDict archives contain no third-party dictionary content. They were independently generated with Python `struct` and `zlib.adler32`, using the v1/v2 field layouts documented in `mdictlib` v0.2.8's test fixture builder and MDict v2 format notes. The v1 index is raw, with 32-bit integers and unterminated one-byte-length summaries; v2 uses 64-bit integers and a packet-wrapped index. The `lzo-v1` and `lzo-v2` files use LZO key and record blocks; the other fixtures use uncompressed blocks.

Each MDX maps `你好` to `世界`, except `v2-gb18030-4byte.mdx`, which maps `𠀀` to `𠀁`. The MDD maps `\\你好.mp3` to the bytes `wave bytes`.

Sources: https://github.com/lonelam/mdictlib/blob/v0.2.8/tests/support/v1.rs and https://github.com/zhansliu/writemdict/blob/master/fileformat.md

`v2-legacy-little-endian.mdx` uses the legacy v2 combination of a little-endian keyword-header checksum and summary strings without terminators. `v2-utf16le.mdx` declares UTF-16LE explicitly.

The four `v2-header-{1,3}` files were built using the same independent envelope generator, then encrypted by the upstream `mdictlib` v0.2.8 test-only implementation (`tests/support/crypto.rs`) with registration code `0123456789abcdeffedcba9876543210` and user ID `user@example.com`. Flag 3 encrypts both the keyword header and index. Their synthetic MDX and MDD content is identical to the other samples.
