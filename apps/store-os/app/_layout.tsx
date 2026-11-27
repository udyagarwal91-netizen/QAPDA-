import { Stack } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';
import { Platform } from 'react-native';

export default function Layout() {
  // Web: save the app on this device so it opens without internet (offline cash billing, decision 0026).
  useEffect(() => {
    if (Platform.OS === 'web' && typeof navigator !== 'undefined' && 'serviceWorker' in navigator && location.protocol === 'https:') {
      void navigator.serviceWorker.register('/sw.js').catch(() => undefined);
    }
  }, []);
  return (
    <>
      <StatusBar style="auto" />
      <Stack screenOptions={{ headerShown: false }} />
    </>
  );
}
