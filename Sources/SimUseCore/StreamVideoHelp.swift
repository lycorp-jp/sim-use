// SPDX-License-Identifier: Apache-2.0

public enum StreamVideoHelp {
    public static let discussion = """
        For FFmpeg, use --format h264 with -f mpegts. The default mjpeg stream
        includes an HTTP status line and headers. You cannot pipe it directly
        to ffmpeg -f mpjpeg, which expects only the multipart body.
        """
}
