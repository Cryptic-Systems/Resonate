#include <jni.h>
#include <lame.h>

#include <algorithm>
#include <cstdint>
#include <limits>
#include <memory>
#include <new>
#include <vector>

namespace {

struct EncoderHandle {
    lame_t lame = nullptr;
    bool finished = false;
};

void throwIllegalState(JNIEnv* env, const char* message) {
    jclass exceptionClass = env->FindClass("java/lang/IllegalStateException");
    if (exceptionClass != nullptr) {
        env->ThrowNew(exceptionClass, message);
    }
}

EncoderHandle* fromHandle(jlong handle) {
    return reinterpret_cast<EncoderHandle*>(static_cast<uintptr_t>(handle));
}

jbyteArray toByteArray(JNIEnv* env, const std::vector<unsigned char>& bytes, size_t length) {
    if (length > static_cast<size_t>(std::numeric_limits<jsize>::max())) {
        throwIllegalState(env, "LAME output block exceeds JNI array limits.");
        return nullptr;
    }
    jbyteArray result = env->NewByteArray(static_cast<jsize>(length));
    if (result == nullptr) return nullptr;
    if (length > 0) {
        env->SetByteArrayRegion(
            result,
            0,
            static_cast<jsize>(length),
            reinterpret_cast<const jbyte*>(bytes.data())
        );
    }
    return result;
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL
Java_com_Aetherion_Resonate_export_OfflineLameJni_nativeCreate(
    JNIEnv* env, jclass, jint sampleRate, jint bitrateKbps) {
    if ((sampleRate != 32000 && sampleRate != 44100 && sampleRate != 48000) ||
        (bitrateKbps != 128 && bitrateKbps != 192 &&
         bitrateKbps != 256 && bitrateKbps != 320)) {
        throwIllegalState(env, "Unsupported LAME output configuration.");
        return 0;
    }

    auto handle = std::unique_ptr<EncoderHandle>(new (std::nothrow) EncoderHandle());
    if (!handle) {
        throwIllegalState(env, "Could not allocate the LAME encoder.");
        return 0;
    }
    handle->lame = lame_init();
    if (handle->lame == nullptr) {
        throwIllegalState(env, "lame_init failed.");
        return 0;
    }

    lame_set_num_channels(handle->lame, 2);
    lame_set_in_samplerate(handle->lame, sampleRate);
    lame_set_out_samplerate(handle->lame, sampleRate);
    lame_set_brate(handle->lame, bitrateKbps);
    lame_set_quality(handle->lame, 2);
    lame_set_mode(handle->lame, JOINT_STEREO);
    // Resonate writes its own ID3v2.4 tag before the MPEG stream.
    lame_set_write_id3tag_automatic(handle->lame, 0);

    if (lame_init_params(handle->lame) < 0) {
        lame_close(handle->lame);
        throwIllegalState(env, "lame_init_params rejected the encoder configuration.");
        return 0;
    }

    return static_cast<jlong>(reinterpret_cast<uintptr_t>(handle.release()));
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_Aetherion_Resonate_export_OfflineLameJni_nativeEncode(
    JNIEnv* env, jclass, jlong nativeHandle, jshortArray pcmArray) {
    EncoderHandle* handle = fromHandle(nativeHandle);
    if (handle == nullptr || handle->lame == nullptr || handle->finished) {
        throwIllegalState(env, "LAME encoder handle is not active.");
        return nullptr;
    }
    if (pcmArray == nullptr) {
        throwIllegalState(env, "PCM input is null.");
        return nullptr;
    }

    const jsize sampleCount = env->GetArrayLength(pcmArray);
    if (sampleCount <= 0 || sampleCount % 2 != 0 || sampleCount > 8192) {
        throwIllegalState(env, "PCM input must be a non-empty bounded stereo block.");
        return nullptr;
    }

    jboolean isCopy = JNI_FALSE;
    jshort* pcm = env->GetShortArrayElements(pcmArray, &isCopy);
    if (pcm == nullptr) return nullptr;

    const int samplesPerChannel = sampleCount / 2;
    const size_t capacity = static_cast<size_t>(1.25 * samplesPerChannel + 7200);
    std::vector<unsigned char> encoded(capacity);
    const int result = lame_encode_buffer_interleaved(
        handle->lame,
        reinterpret_cast<short int*>(pcm),
        samplesPerChannel,
        encoded.data(),
        static_cast<int>(encoded.size())
    );
    env->ReleaseShortArrayElements(pcmArray, pcm, JNI_ABORT);

    if (result < 0) {
        throwIllegalState(env, "LAME failed while encoding a PCM block.");
        return nullptr;
    }
    return toByteArray(env, encoded, static_cast<size_t>(result));
}

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_Aetherion_Resonate_export_OfflineLameJni_nativeFinish(
    JNIEnv* env, jclass, jlong nativeHandle) {
    EncoderHandle* handle = fromHandle(nativeHandle);
    if (handle == nullptr || handle->lame == nullptr || handle->finished) {
        throwIllegalState(env, "LAME encoder cannot be finalized.");
        return nullptr;
    }

    std::vector<unsigned char> encoded(7200);
    const int result = lame_encode_flush(
        handle->lame,
        encoded.data(),
        static_cast<int>(encoded.size())
    );
    if (result < 0) {
        throwIllegalState(env, "LAME failed to flush the MP3 stream.");
        return nullptr;
    }
    handle->finished = true;
    return toByteArray(env, encoded, static_cast<size_t>(result));
}

extern "C" JNIEXPORT void JNICALL
Java_com_Aetherion_Resonate_export_OfflineLameJni_nativeDestroy(
    JNIEnv*, jclass, jlong nativeHandle) {
    EncoderHandle* handle = fromHandle(nativeHandle);
    if (handle == nullptr) return;
    if (handle->lame != nullptr) {
        lame_close(handle->lame);
        handle->lame = nullptr;
    }
    delete handle;
}
