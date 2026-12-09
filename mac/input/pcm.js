class PCMRecorder extends AudioWorkletProcessor {
  constructor({processorOptions}) {
    super();
    this.channels = processorOptions.channels;
    this.samples = new Int16Array(4800 * this.channels);
    this.offset = 0;
  }
  process(inputs) {
    const input = inputs[0];
    if (!input.length) return true;
    for (let i = 0; i < input[0].length; i++) {
      for (let ch = 0; ch < this.channels; ch++) {
        const value = (input[ch] || input[0])[i];
        this.samples[this.offset++] = Math.round(Math.min(1, Math.max(-1, value)) * (value < 0 ? 32768 : 32767));
      }
      if (this.offset === this.samples.length) {
        this.port.postMessage(this.samples.buffer, [this.samples.buffer]);
        this.samples = new Int16Array(4800 * this.channels);
        this.offset = 0;
      }
    }
    return true;
  }
}
registerProcessor("pcm-recorder", PCMRecorder);
