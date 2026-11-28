/**
 * Reads a QR code or a typed serial. In the web version the phone or laptop camera is used (BarcodeDetector where the
 * browser has it, otherwise jsQR); a USB/Bluetooth scanner types the code and presses Enter; or the serial printed
 * under the QR can be typed. The installable app will use the native camera (needs the Expo account, later).
 */
import jsQR from 'jsqr';
import { createElement, useEffect, useRef, useState } from 'react';
import { Platform, TextInput, View } from 'react-native';
import { Button, P, useTheme } from './ui';

type Detector = { detect: (src: CanvasImageSource) => Promise<Array<{ rawValue: string }>> };

export function Scanner({ onScan, label, startCamera = false }: { onScan: (text: string) => void; label: string; startCamera?: boolean }) {
  const t = useTheme();
  const [text, setText] = useState('');
  const [camera, setCamera] = useState(startCamera && Platform.OS === 'web');
  const [err, setErr] = useState<string | null>(null);
  const video = useRef<HTMLVideoElement | null>(null);
  const last = useRef('');
  const handler = useRef(onScan);
  handler.current = onScan;

  // The camera sees a held code many times a second: it reports a code only when it differs from the last one it saw.
  const emit = (code: string, fromCamera = false) => {
    if (fromCamera && code === last.current) return;
    last.current = fromCamera ? code : '';
    try { (navigator as Navigator & { vibrate?: (ms: number) => boolean }).vibrate?.(40); } catch { /* not supported */ }
    handler.current(code);
  };

  useEffect(() => {
    if (!camera || Platform.OS !== 'web') return;
    let stream: MediaStream | null = null;
    let stop = false;
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    const W = window as unknown as { BarcodeDetector?: (new (o: { formats: string[] }) => Detector) & { getSupportedFormats?: () => Promise<string[]> } };
    let detector: Detector | null = null;
    (async () => {
      try {
        if (W.BarcodeDetector) {
          // QR stickers and labels, plus the printed barcodes already on goods (EAN, UPC, Code 128) where the browser reads them.
          const supported = (await W.BarcodeDetector.getSupportedFormats?.().catch(() => ['qr_code'])) ?? ['qr_code'];
          detector = new W.BarcodeDetector({ formats: ['qr_code', 'ean_13', 'ean_8', 'upc_a', 'code_128'].filter((f) => supported.includes(f)) });
        }
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false });
        const v = video.current;
        if (!v || stop) return;
        v.srcObject = stream;
        await v.play();
        const tick = async () => {
          if (stop || !video.current) return;
          const el = video.current;
          if (el.readyState >= 2 && el.videoWidth) {
            try {
              if (detector) {
                const r = await detector.detect(el);
                if (r[0]?.rawValue) emit(r[0].rawValue, true);
              } else if (ctx) {
                canvas.width = el.videoWidth; canvas.height = el.videoHeight;
                ctx.drawImage(el, 0, 0);
                const img = ctx.getImageData(0, 0, canvas.width, canvas.height);
                const r = jsQR(img.data, img.width, img.height);
                if (r?.data) emit(r.data, true);
              }
            } catch { /* keep scanning */ }
          }
          setTimeout(() => void tick(), 200);
        };
        void tick();
      } catch {
        setErr('The camera could not be opened. Allow camera access, or type the code printed under the QR.');
        setCamera(false);
      }
    })();
    return () => { stop = true; stream?.getTracks().forEach((tr) => tr.stop()); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [camera]);

  const submit = () => { const v = text.trim(); if (v) { emit(v); setText(''); } };

  return (
    <View style={{ gap: 10 }}>
      {camera && Platform.OS === 'web'
        ? createElement('video', { ref: video, muted: true, playsInline: true, 'aria-label': 'Camera view for scanning',
            style: { width: '100%', aspectRatio: '4 / 3', objectFit: 'cover', borderRadius: 12, background: '#000' } })
        : null}
      {Platform.OS === 'web'
        ? <Button title={camera ? 'Stop camera' : 'Scan with camera'} variant={camera ? 'outline' : 'primary'} onPress={() => { setErr(null); setCamera(!camera); }} />
        : null}
      <View style={{ flexDirection: 'row', gap: 8, alignItems: 'center' }}>
        <TextInput accessibilityLabel={label} placeholder={label} placeholderTextColor={t.muted} value={text} onChangeText={setText}
          autoCapitalize="characters" autoCorrect={false} onSubmitEditing={submit} returnKeyType="done"
          style={{ flex: 1, minWidth: 0, minHeight: 52, borderWidth: 1, borderRadius: 12, paddingHorizontal: 14, fontSize: 18, color: t.text, borderColor: t.border, backgroundColor: t.card, fontFamily: Platform.OS === 'web' ? 'monospace' : undefined }} />
        <View style={{ width: 96 }}><Button title="Add" variant="outline" onPress={submit} /></View>
      </View>
      {err ? <P muted size={14}>{err}</P> : null}
    </View>
  );
}
