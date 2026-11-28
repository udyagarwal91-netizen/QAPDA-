/** Store OS building blocks: large text, big touch targets, usable one-handed (specs/store-os). */
import type { ReactNode } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Text, TextInput, useColorScheme, View, type TextInputProps } from 'react-native';

const light = { bg: '#fcfbf8', card: '#ffffff', text: '#1f2433', muted: '#636b7d', border: '#e6e3dc', primary: '#2f3f99', onPrimary: '#ffffff', accent: '#e6e9f8', success: '#1f7a46', warning: '#9a6400', danger: '#b3261e' };
const dark = { bg: '#141826', card: '#1c2132', text: '#f1efe9', muted: '#a7adbd', border: '#30364a', primary: '#9aa8ef', onPrimary: '#141826', accent: '#272d45', success: '#6fcf97', warning: '#f2c46d', danger: '#f28b82' };
export function useTheme() { return useColorScheme() === 'dark' ? dark : light; }

export function Screen({ children }: { children: ReactNode }) {
  const t = useTheme();
  return (
    <ScrollView style={{ backgroundColor: t.bg }} contentContainerStyle={styles.screen} keyboardShouldPersistTaps="handled">
      <View style={styles.inner}>{children}</View>
    </ScrollView>
  );
}

export function Brand({ subtitle }: { subtitle?: string }) {
  const t = useTheme();
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10, marginBottom: 8 }}>
      <Text style={{ backgroundColor: t.primary, color: t.onPrimary, fontWeight: '800', paddingHorizontal: 8, paddingVertical: 4, borderRadius: 8, overflow: 'hidden' }}>QAPDA</Text>
      <Text style={{ color: t.text, fontWeight: '600', fontSize: 17 }}>{subtitle ?? 'Store'}</Text>
    </View>
  );
}

export function Card({ title, children, tone }: { title?: string; children?: ReactNode; tone?: 'accent' }) {
  const t = useTheme();
  return (
    <View style={[styles.card, { backgroundColor: tone === 'accent' ? t.accent : t.card, borderColor: t.border }]}>
      {title ? <Text style={[styles.h2, { color: t.text }]}>{title}</Text> : null}
      {children}
    </View>
  );
}

export function P({ children, muted, bold, size }: { children: ReactNode; muted?: boolean; bold?: boolean; size?: number }) {
  const t = useTheme();
  return <Text style={{ color: muted ? t.muted : t.text, fontSize: size ?? 16, lineHeight: (size ?? 16) * 1.4, fontWeight: bold ? '700' : '400' }}>{children}</Text>;
}

export function Button({ title, onPress, variant = 'primary', disabled, busy }: { title: string; onPress: () => void; variant?: 'primary' | 'outline' | 'ghost'; disabled?: boolean; busy?: boolean }) {
  const t = useTheme();
  const bg = variant === 'primary' ? t.primary : 'transparent';
  const fg = variant === 'primary' ? t.onPrimary : t.text;
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={title} disabled={disabled || busy} onPress={onPress}
      style={({ pressed }) => [styles.button, { backgroundColor: bg, borderColor: variant === 'outline' ? t.border : bg, opacity: disabled ? 0.5 : pressed ? 0.85 : 1 }]}>
      {busy ? <ActivityIndicator color={fg} /> : <Text style={{ color: fg, fontWeight: '700', fontSize: 17 }}>{title}</Text>}
    </Pressable>
  );
}

export function Field({ label, hint, ...props }: TextInputProps & { label: string; hint?: string }) {
  const t = useTheme();
  return (
    <View style={{ gap: 6 }}>
      <Text style={{ color: t.text, fontWeight: '600', fontSize: 15 }}>{label}</Text>
      <TextInput accessibilityLabel={label} placeholderTextColor={t.muted} {...props}
        style={[styles.input, { color: t.text, borderColor: t.border, backgroundColor: t.card }]} />
      {hint ? <Text style={{ color: t.muted, fontSize: 13 }}>{hint}</Text> : null}
    </View>
  );
}

export function Notice({ tone = 'info', children }: { tone?: 'info' | 'success' | 'warning' | 'danger'; children: ReactNode }) {
  const t = useTheme();
  const c = tone === 'success' ? t.success : tone === 'warning' ? t.warning : tone === 'danger' ? t.danger : t.primary;
  return (
    <View accessibilityRole={tone === 'danger' ? 'alert' : undefined} style={{ borderWidth: 1, borderColor: c, borderRadius: 10, padding: 12 }}>
      <Text style={{ color: c, fontSize: 15 }}>{children}</Text>
    </View>
  );
}

export function Choice({ label, detail, selected, onPress }: { label: string; detail?: string; selected: boolean; onPress: () => void }) {
  const t = useTheme();
  return (
    <Pressable accessibilityRole="radio" accessibilityState={{ selected }} accessibilityLabel={label} onPress={onPress}
      style={[styles.choice, { borderColor: selected ? t.primary : t.border, backgroundColor: selected ? t.accent : t.card }]}>
      <Text style={{ color: t.text, fontWeight: '700', fontSize: 17 }}>{label}</Text>
      {detail ? <Text style={{ color: t.muted, fontSize: 14 }}>{detail}</Text> : null}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  screen: { flexGrow: 1, padding: 16, paddingTop: 48 },
  inner: { width: '100%', maxWidth: 560, alignSelf: 'center', gap: 16 },
  card: { borderWidth: 1, borderRadius: 14, padding: 16, gap: 12 },
  h2: { fontSize: 19, fontWeight: '700' },
  button: { minHeight: 52, borderRadius: 12, borderWidth: 1, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 16 },
  input: { minHeight: 52, borderWidth: 1, borderRadius: 12, paddingHorizontal: 14, fontSize: 18 },
  choice: { borderWidth: 2, borderRadius: 12, padding: 14, gap: 2 },
});
