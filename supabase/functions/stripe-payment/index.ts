type PaymentStatus = "approved" | "declined" | "incorrect_card_data";
type CardBrand = "Visa" | "Mastercard" | "American Express";

interface TestCardResult {
  status: PaymentStatus;
  brand: CardBrand;
  message: string;
}

interface PaymentRequest {
  cardName: string;
  cardNumber: string;
  expiry: string;
  cvv: string;
  totalPrice: number;
}

const TEST_CARDS: Readonly<Record<string, TestCardResult>> = Object.freeze({
  "4242424242424242": {
    status: "approved",
    brand: "Visa",
    message: "Pagamento aprovado.",
  },
  "5555555555554444": {
    status: "approved",
    brand: "Mastercard",
    message: "Pagamento aprovado.",
  },
  "378282246310005": {
    status: "approved",
    brand: "American Express",
    message: "Pagamento aprovado.",
  },
  "4000000000000002": {
    status: "declined",
    brand: "Visa",
    message: "Pagamento negado pelo simulador.",
  },
  "4000000000000127": {
    status: "incorrect_card_data",
    brand: "Visa",
    message: "Dados do cartão incorretos.",
  },
});

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function isPaymentRequest(value: unknown): value is PaymentRequest {
  if (!value || typeof value !== "object") return false;

  const request = value as Partial<PaymentRequest>;
  return (
    typeof request.cardName === "string" &&
    request.cardName.trim().length >= 3 &&
    typeof request.cardNumber === "string" &&
    /^\d{13,16}$/.test(request.cardNumber.replace(/\s+/g, "")) &&
    typeof request.expiry === "string" &&
    /^(0[1-9]|1[0-2])\/\d{2}$/.test(request.expiry) &&
    typeof request.cvv === "string" &&
    /^\d{3,4}$/.test(request.cvv) &&
    typeof request.totalPrice === "number" &&
    Number.isFinite(request.totalPrice) &&
    request.totalPrice > 0
  );
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse({ message: "Método não permitido." }, 405);
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonResponse({ message: "Corpo da requisição inválido." }, 400);
  }

  if (!isPaymentRequest(body)) {
    return jsonResponse({
      status: "incorrect_card_data",
      message: "Dados do cartão incorretos.",
    });
  }

  const cardNumber = body.cardNumber.replace(/\s+/g, "");
  const result = TEST_CARDS[cardNumber];

  // A short delay makes the asynchronous simulator behave like a payment gateway.
  await new Promise((resolve) => setTimeout(resolve, 900));

  if (!result) {
    return jsonResponse({
      status: "incorrect_card_data",
      message: "Dados do cartão incorretos.",
    });
  }

  return jsonResponse({
    ...result,
    ...(result.status === "approved" ? { paymentId: `sim_${crypto.randomUUID()}` } : {}),
  });
});
