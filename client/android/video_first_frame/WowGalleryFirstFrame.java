package io.flutter.plugins.videoplayer;

import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.EventChannel;
import java.util.HashMap;
import java.util.Map;

/** Replay startup and allow QA to observe subsequent native output handoffs. */
final class WowGalleryFirstFrame implements AnalyticsListener, EventChannel.StreamHandler {
  private final ExoPlayer player;
  private final EventChannel channel;
  private EventChannel.EventSink sink;
  private long decoderInitializedAtMs = -1;
  private long decoderDurationMs;
  private Map<String, Object> firstFrame;
  private Object outputWithFrame;

  static Runnable bind(BinaryMessenger messenger, VideoPlayer video, long id) {
    WowGalleryFirstFrame relay = new WowGalleryFirstFrame(messenger, video.getExoPlayer(), id);
    return relay::close;
  }

  private WowGalleryFirstFrame(BinaryMessenger messenger, ExoPlayer player, long id) {
    this.player = player;
    channel = new EventChannel(messenger, "io.wowgallery.wowgallery/first_frame/" + id);
    channel.setStreamHandler(this);
    player.addAnalyticsListener(this);
  }

  @Override
  public void onVideoDecoderInitialized(
      AnalyticsListener.EventTime eventTime, String name,
      long initializedTimestampMs, long initializationDurationMs) {
    decoderInitializedAtMs = initializedTimestampMs;
    decoderDurationMs = initializationDurationMs;
  }

  @Override
  public void onRenderedFirstFrame(
      AnalyticsListener.EventTime eventTime, Object output, long renderTimeMs) {
    if (firstFrame != null) {
      if (outputWithFrame != output && sink != null) sink.success(Boolean.TRUE);
      outputWithFrame = output;
      return;
    }
    outputWithFrame = output;
    firstFrame = new HashMap<>();
    firstFrame.put("rendered", true);
    if (decoderInitializedAtMs >= 0 && renderTimeMs >= decoderInitializedAtMs) {
      firstFrame.put("decoderDurationMs", decoderDurationMs);
      firstFrame.put("decoderToRenderMs", renderTimeMs - decoderInitializedAtMs);
    }
    if (sink != null) sink.success(firstFrame);
  }

  @Override
  public void onListen(Object arguments, EventChannel.EventSink events) {
    sink = events;
    if (firstFrame != null) events.success(firstFrame);
  }

  @Override
  public void onCancel(Object arguments) {
    sink = null;
  }

  private void close() {
    channel.setStreamHandler(null);
    if (sink != null) sink.endOfStream();
    sink = null;
    player.removeAnalyticsListener(this);
  }
}
