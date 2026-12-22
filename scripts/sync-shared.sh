#!/bin/sh
# Copy shared email helpers next to each function so each deploys on its own.
cd "$(dirname "$0")/../supabase/functions" || exit 1
for f in send-invoice track-open invoice-public reminders daily-digest send-update google-oauth task-sync calendar-feed calendar-event invoice-pay stripe-webhook email-sync places ask; do
  cp _shared/mail.ts "$f/mail.ts"
done
cp ../../app/src/lib/agreementTemplate.ts _shared/agreementTemplate.ts # the agreement PDF prints the app's own clause text
for f in send-invoice reminders; do cp _shared/invoice-mail.ts _shared/invoice-pdf.ts _shared/agreement-pdf.ts _shared/agreementTemplate.ts "$f/"; done
for f in daily-digest send-update; do cp _shared/update-mail.ts "$f/update-mail.ts"; done
for f in google-oauth task-sync calendar-feed calendar-event email-sync widget; do cp _shared/google.ts "$f/google.ts"; done
for f in invoice-pay stripe-webhook; do cp _shared/stripe.ts "$f/stripe.ts"; done
