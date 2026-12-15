package com.pixora.app

import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.EOFException
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.RandomAccessFile
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

/**
 * Zero-heap native binary delta patcher for WDP1 (Warda Delta Patch v1 — bsdiff algorithm with GZIP streams).
 * Memory-maps the installed APK via FileChannel.map(READ_ONLY) so reconstructing a 75–250 MB APK
 * consumes almost zero Java heap memory and preserves the exact bit-for-bit Android v2/v3 release signature!
 */
object DeltaPatcher {
    private const val MAGIC = "WDP1"
    private const val HEADER_SIZE = 32L

    data class PatchResult(
        val ok: Boolean,
        val sha256: String = "",
        val error: String = ""
    )

    fun sha256OfFile(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(65536)
        FileInputStream(file).use { fis ->
            while (true) {
                val r = fis.read(buf)
                if (r <= 0) break
                md.update(buf, 0, r)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /**
     * Reads bsdiff signed 64-bit little-endian `offtin` integer.
     */
    private fun readOfftin(input: InputStream, buf: ByteArray): Long {
        readFully(input, buf, 0, 8)
        var y: Long = (buf[7].toInt() and 0x7F).toLong()
        y = (y shl 8) or (buf[6].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[5].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[4].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[3].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[2].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[1].toInt() and 0xFF).toLong()
        y = (y shl 8) or (buf[0].toInt() and 0xFF).toLong()
        if ((buf[7].toInt() and 0x80) != 0) {
            y = -y
        }
        return y
    }

    private fun readFully(input: InputStream, buf: ByteArray, off: Int, len: Int) {
        var total = 0
        while (total < len) {
            val r = input.read(buf, off + total, len - total)
            if (r < 0) throw EOFException("Unexpected EOF inside WDP1 stream")
            total += r
        }
    }

    private class BoundedFileSliceStream(
        private val raf: RandomAccessFile,
        private val startOffset: Long,
        private val length: Long
    ) : InputStream() {
        private var pos = 0L
        private val single = ByteArray(1)

        override fun read(): Int {
            val r = read(single, 0, 1)
            return if (r == -1) -1 else (single[0].toInt() and 0xFF)
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (pos >= length) return -1
            val toRead = minOf(len.toLong(), length - pos).toInt()
            raf.seek(startOffset + pos)
            val r = raf.read(b, off, toRead)
            if (r > 0) pos += r
            return r
        }

        override fun close() {
            raf.close()
        }
    }

    fun applyPatch(
        oldFile: File,
        patchFile: File,
        outFile: File,
        expectedSha256: String? = null
    ): PatchResult {
        if (!oldFile.exists()) return PatchResult(false, error = "Installed APK not found")
        if (!patchFile.exists() || patchFile.length() < HEADER_SIZE) {
            return PatchResult(false, error = "Invalid delta patch file")
        }

        val patchTotalLen = patchFile.length()
        val newSize: Long
        val ctrlGzLen: Long
        val diffGzLen: Long

        DataInputStream(BufferedInputStream(FileInputStream(patchFile))).use { headerIn ->
            val magicBytes = ByteArray(4)
            headerIn.readFully(magicBytes)
            val magic = String(magicBytes, Charsets.US_ASCII)
            if (magic != MAGIC) {
                return PatchResult(false, error = "Unsupported patch magic: $magic")
            }
            newSize = headerIn.readLong()
            ctrlGzLen = headerIn.readLong()
            diffGzLen = headerIn.readLong()
            headerIn.readInt() // reserved
        }

        if (newSize <= 0L || ctrlGzLen <= 0L || diffGzLen <= 0L ||
            HEADER_SIZE + ctrlGzLen + diffGzLen >= patchTotalLen
        ) {
            return PatchResult(false, error = "Corrupt WDP1 header dimensions")
        }

        val ctrlOffset = HEADER_SIZE
        val diffOffset = ctrlOffset + ctrlGzLen
        val extraOffset = diffOffset + diffGzLen
        val extraGzLen = patchTotalLen - extraOffset

        val oldSize = oldFile.length()
        val tmpOut = File(outFile.parentFile, "${outFile.name}.patching")
        if (tmpOut.exists()) tmpOut.delete()

        val oldRaf = RandomAccessFile(oldFile, "r")
        val oldChannel = oldRaf.channel
        val oldMap: MappedByteBuffer = oldChannel.map(FileChannel.MapMode.READ_ONLY, 0, oldSize)

        val ctrlIn = GZIPInputStream(
            BoundedFileSliceStream(RandomAccessFile(patchFile, "r"), ctrlOffset, ctrlGzLen),
            32768
        )
        val diffIn = GZIPInputStream(
            BoundedFileSliceStream(RandomAccessFile(patchFile, "r"), diffOffset, diffGzLen),
            65536
        )
        val extraIn = GZIPInputStream(
            BoundedFileSliceStream(RandomAccessFile(patchFile, "r"), extraOffset, extraGzLen),
            65536
        )

        val md = MessageDigest.getInstance("SHA-256")
        val chunkBuf = ByteArray(65536)
        val offtinBuf = ByteArray(8)

        try {
            BufferedOutputStream(FileOutputStream(tmpOut), 65536).use { out ->
                var oldPos = 0L
                var newPos = 0L

                while (newPos < newSize) {
                    val addLen = readOfftin(ctrlIn, offtinBuf)
                    val extraLen = readOfftin(ctrlIn, offtinBuf)
                    val seekOffset = readOfftin(ctrlIn, offtinBuf)

                    if (addLen < 0L || extraLen < 0L || newPos + addLen + extraLen > newSize) {
                        throw IllegalStateException("Corrupt WDP1 control block")
                    }

                    // 1) Add diff bytes to oldFile bytes
                    var remAdd = addLen
                    while (remAdd > 0L) {
                        val step = minOf(remAdd, chunkBuf.size.toLong()).toInt()
                        readFully(diffIn, chunkBuf, 0, step)
                        for (i in 0 until step) {
                            val idx = oldPos + i
                            if (idx in 0L until oldSize) {
                                val oldByte = oldMap.get(idx.toInt()).toInt() and 0xFF
                                val diffByte = chunkBuf[i].toInt() and 0xFF
                                chunkBuf[i] = ((oldByte + diffByte) and 0xFF).toByte()
                            }
                        }
                        out.write(chunkBuf, 0, step)
                        md.update(chunkBuf, 0, step)
                        oldPos += step
                        newPos += step
                        remAdd -= step
                    }

                    // 2) Copy literal extra bytes
                    var remExtra = extraLen
                    while (remExtra > 0L) {
                        val step = minOf(remExtra, chunkBuf.size.toLong()).toInt()
                        readFully(extraIn, chunkBuf, 0, step)
                        out.write(chunkBuf, 0, step)
                        md.update(chunkBuf, 0, step)
                        newPos += step
                        remExtra -= step
                    }

                    // 3) Advance oldPos by signed seekOffset
                    oldPos += seekOffset
                }
                out.flush()
            }

            val actualSha256 = md.digest().joinToString("") { "%02x".format(it) }
            if (!expectedSha256.isNullOrBlank() &&
                !actualSha256.equals(expectedSha256.trim(), ignoreCase = true)
            ) {
                tmpOut.delete()
                return PatchResult(
                    false,
                    sha256 = actualSha256,
                    error = "SHA-256 mismatch after delta patch"
                )
            }

            if (outFile.exists()) outFile.delete()
            if (!tmpOut.renameTo(outFile)) {
                tmpOut.copyTo(outFile, overwrite = true)
                tmpOut.delete()
            }
            return PatchResult(true, sha256 = actualSha256)
        } catch (e: Exception) {
            try { tmpOut.delete() } catch (_: Exception) {}
            return PatchResult(false, error = e.message ?: "Patch failed")
        } finally {
            try { ctrlIn.close() } catch (_: Exception) {}
            try { diffIn.close() } catch (_: Exception) {}
            try { extraIn.close() } catch (_: Exception) {}
            try { oldChannel.close() } catch (_: Exception) {}
            try { oldRaf.close() } catch (_: Exception) {}
        }
    }
}
