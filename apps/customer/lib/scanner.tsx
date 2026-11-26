'use client';
/**
 * Reads QR codes and serials three ways: the device camera (BarcodeDetector where the browser has it, otherwise jsQR),
 * a USB/Bluetooth scanner (it types the code and presses Enter), or typing the serial printed under the QR.
 */
import jsQR from 'jsqr';
import { useEffect, useRef, useState } from 'react';
import { Button, Input } from '@qapda/ui';

type Detector = { detect: (src: CanvasImageSource) => Promise<Array<{ rawValue: string }>> };

export function Scanner({ onScan, label = 'Scan or type a serial' }: { onScan: (text: string) => void; label?: string }) {
  const [text, setText] = useState('');
  const [camera, setCamera] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const video = useRef<HTMLVideoElement>(null);
  const last = useRef<{ code: string; at: number }>({ code: '', at: 0 });
  const input = useRef<HTMLInputElement>(null);

  // Typed or USB-scanned codes always count. The camera sees a held piece many times a second, so it reports a code
  // only when it differs from the last code the camera saw (moving to the next piece).
  const emit = (code: string, fromCamera = false) => {
    if (fromCamera && code === last.current.code) return;
    last.current = { code: fromCamera ? code : '', at: Date.now() };
    try { navigator.vibrate?.(40); } catch { /* not supported */ }
    onScan(code);
  };

  useEffect(() => {
    if (!camera) return;
    let stream: MediaStream | null = null;
    let stop = false;
    const canvas = document.createElement('canvas');
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    const W = window as unknown as { BarcodeDetector?: new (o: { formats: string[] }) => Detector };
    const detector = W.BarcodeDetector ? new W.BarcodeDetector({ formats: ['qr_code'] }) : null;
    (async () => {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' }, audio: false });
        if (!video.current) return;
        video.current.srcObject = stream;
        await video.current.play();
        const tick = async () => {
          if (stop || !video.current) return;
          const v = video.current;
          if (v.readyState >= 2 && v.videoWidth) {
            try {
              if (detector) {
                const r = await detector.detect(v);
                if (r[0]?.rawValue) emit(r[0].rawValue, true);
              } else if (ctx) {
                canvas.width = v.videoWidth; canvas.height = v.videoHeight;
                ctx.drawImage(v, 0, 0);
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
        setErr('The camera could not be opened. Allow camera access, or use a scanner or type the serial.');
        setCamera(false);
      }
    })();
    return () => { stop = true; stream?.getTracks().forEach((t) => t.stop()); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [camera]);

  return (
    <div className="flex flex-col gap-2">
      <form className="flex gap-2" onSubmit={(e) => { e.preventDefault(); if (text.trim()) { emit(text.trim()); setText(''); } input.current?.focus(); }}>
        <Input ref={input} autoFocus aria-label={label} placeholder={label} value={text} onChange={(e) => setText(e.target.value)} className="font-mono" />
        <Button type="submit" variant="outline">Add</Button>
        <Button type="button" variant={camera ? 'primary' : 'outline'} onClick={() => { setErr(null); setCamera(!camera); }}>{camera ? 'Stop camera' : 'Camera'}</Button>
      </form>
      {camera && <video ref={video} muted playsInline className="aspect-video w-full max-w-md rounded-md bg-black" aria-label="Camera view for scanning" />}
      {err && <p className="text-sm text-danger">{err}</p>}
    </div>
  );
}

/** Saves bytes as a file download in the browser. */
export function downloadPdf(bytes: Uint8Array, name: string) {
  const url = URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'application/pdf' }));
  const a = document.createElement('a'); a.href = url; a.download = name; a.click();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}
