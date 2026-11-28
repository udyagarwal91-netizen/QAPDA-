# core/engage

Brand wallet (prepaid credits), AI listing and WhatsApp campaigns / bot. Database: `supabase/migrations/0029_wallet_ai_whatsapp.sql`
(schema `engage`). Spec: `specs/engage/SPEC.md`. The AI model (`core/ai-gateway`) and the WhatsApp provider (`core/notify`)
plug in behind these functions later — see decision 0024.
