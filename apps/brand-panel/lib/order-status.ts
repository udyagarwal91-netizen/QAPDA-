/** How a brand's part of an order is labelled on screen. */
export const ORDER_STATUS: Record<string, { label: string; tone: 'warning' | 'info' | 'success' | 'neutral' | 'danger' }> = {
  awaiting_payment: { label: 'Waiting for the shop\'s payment', tone: 'neutral' }, placed: { label: 'To pack', tone: 'warning' }, packing: { label: 'Packing', tone: 'info' }, dispatched: { label: 'Dispatched', tone: 'success' },
  received: { label: 'Received', tone: 'success' }, cancelled: { label: 'Cancelled', tone: 'danger' },
};
