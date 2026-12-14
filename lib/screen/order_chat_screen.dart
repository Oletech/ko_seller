import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../model/chat_message.dart';
import '../model/order_chat_summary.dart';
import '../model/order_item.dart';
import '../model/seller_profile.dart';
import '../services/order_chat_service.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

/// Ready-made replies for the steps of a sale. Tapping one fills the input,
/// so the seller can still edit it before sending.
const List<String> kSellerQuickReplies = <String>[
  'Yes, it is in stock.',
  'Your order is ready.',
  'Please send the payment SMS or receipt.',
  'I am on the way.',
  'You can pick it up at my shop.',
];

class SellerOrderChatScreen extends StatefulWidget {
  const SellerOrderChatScreen({
    super.key,
    required this.order,
    required this.seller,
    this.conversationId = '',
    OrderChatService? service,
  }) : _service = service;

  final SellerOrder order;
  final SellerProfile seller;

  /// The existing chat to open. Empty: the id is built from the order.
  final String conversationId;
  final OrderChatService? _service;

  @override
  State<SellerOrderChatScreen> createState() => _SellerOrderChatScreenState();
}

class _SellerOrderChatScreenState extends State<SellerOrderChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final ImagePicker _picker = ImagePicker();
  bool _isSending = false;
  bool _isSendingPhoto = false;
  bool _cardOpen = true;
  int _lastCount = 0;

  late final OrderChatService _service =
      widget._service ?? OrderChatService();

  String get _conversationId => widget.conversationId.trim().isNotEmpty
      ? widget.conversationId.trim()
      : _service.buildConversationId(
        orderDocumentId: widget.order.orderDocumentId,
        sellerId: widget.order.product.sellerId.trim().isNotEmpty
            ? widget.order.product.sellerId.trim()
            : widget.seller.productSellerId,
        buyerId: widget.order.buyer.userId,
      );

  @override
  void initState() {
    super.initState();
    _service.markReadBySeller(_conversationId);
  }

  @override
  void dispose() {
    _service.markReadBySeller(_conversationId);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showError(Object error, String fallback) {
    if (!mounted) return;
    var text = fallback;
    if (error is FirebaseFunctionsException &&
        (error.message ?? '').trim().isNotEmpty) {
      text = error.message!.trim();
    } else if (error is StateError) {
      text = error.message;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _isSending) {
      return;
    }

    setState(() => _isSending = true);
    try {
      await _service.sendSellerMessage(
        order: widget.order,
        seller: widget.seller,
        text: text,
        conversationId: _conversationId,
      );
      _controller.clear();
    } catch (error) {
      _showError(error, 'The message was not sent. Try again.');
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _pickPhoto() async {
    if (_isSendingPhoto) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 75,
      );
    } catch (error) {
      _showError(error, 'Could not open the camera or gallery.');
      return;
    }
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;

    final captionController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send photo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: captionController,
              maxLength: 500,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Add a caption (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerGreen),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    final caption = captionController.text;
    captionController.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _isSendingPhoto = true);
    try {
      await _service.sendSellerImage(
        order: widget.order,
        seller: widget.seller,
        bytes: bytes,
        caption: caption,
        conversationId: _conversationId,
      );
    } catch (error) {
      _showError(error, 'The photo was not sent. Try again.');
    } finally {
      if (mounted) setState(() => _isSendingPhoto = false);
    }
  }

  void _scrollToEndSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final buyerName = widget.order.buyer.name.trim();
    final orderNumber = widget.order.orderNumber.trim();
    return Scaffold(
      backgroundColor: const Color(0xfff5f6f6),
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: sellerGreen.withValues(alpha: 0.12),
              child: Text(
                buyerName.isNotEmpty ? buyerName[0].toUpperCase() : 'B',
                style: const TextStyle(
                  color: sellerGreen,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    buyerName.isNotEmpty ? buyerName : 'Buyer',
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    orderNumber.isNotEmpty ? 'Order #$orderNumber' : 'Order chat',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          StreamBuilder<OrderChatSummary?>(
            stream: _service.watchOrderSummary(_conversationId),
            builder: (context, snapshot) => _OrderCard(
              summary: snapshot.data,
              fallbackTitle: widget.order.product.title,
              open: _cardOpen,
              onToggle: () => setState(() => _cardOpen = !_cardOpen),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<ChatMessage>>(
              stream: _service.watchMessages(_conversationId),
              builder: (context, snapshot) {
                final messages = snapshot.data ?? const <ChatMessage>[];
                if (snapshot.connectionState == ConnectionState.waiting &&
                    messages.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }

                if (messages.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No messages yet. Say hello to the buyer, confirm '
                        'the items, and agree on payment and delivery.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black54),
                      ),
                    ),
                  );
                }

                if (messages.length != _lastCount) {
                  _lastCount = messages.length;
                  _scrollToEndSoon();
                  // A new message arrived while the chat is open.
                  _service.markReadBySeller(_conversationId);
                }

                return ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    final previous = index > 0 ? messages[index - 1] : null;
                    final next =
                        index + 1 < messages.length ? messages[index + 1] : null;
                    final showDay = previous == null ||
                        !_sameDay(previous.createdAt, message.createdAt);
                    final firstOfGroup = previous == null ||
                        showDay ||
                        previous.senderRole != message.senderRole;
                    final lastOfGroup = next == null ||
                        next.senderRole != message.senderRole ||
                        !_sameDay(next.createdAt, message.createdAt);
                    return Column(
                      children: [
                        if (showDay) _DaySeparator(date: message.createdAt),
                        _ChatBubble(
                          message: message,
                          isMine: message.isSellerMessage,
                          firstOfGroup: firstOfGroup,
                          lastOfGroup: lastOfGroup,
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          if (_isSendingPhoto)
            const LinearProgressIndicator(minHeight: 2, color: sellerGreen),
          _QuickReplies(
            onPick: (text) {
              _controller.text = text;
              _controller.selection =
                  TextSelection.collapsed(offset: text.length);
            },
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 12, 12),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Send a photo',
                    onPressed: _isSendingPhoto ? null : _pickPhoto,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    color: sellerGreen,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: 'Write a message',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _isSending ? null : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: sellerGreen,
                    ),
                    icon: _isSending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _sameDay(DateTime? a, DateTime? b) {
  // A message still being sent has no time yet: it belongs to today.
  final x = a ?? DateTime.now();
  final y = b ?? DateTime.now();
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.summary,
    required this.fallbackTitle,
    required this.open,
    required this.onToggle,
  });

  final OrderChatSummary? summary;
  final String fallbackTitle;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final s = summary;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: s == null ? null : onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              child: Row(
                children: [
                  const Icon(Icons.receipt_long_outlined, color: sellerGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s == null
                              ? fallbackTitle
                              : "Buyer's order · ${s.itemCount} item${s.itemCount == 1 ? '' : 's'}",
                          style: const TextStyle(fontWeight: FontWeight.w700),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          s == null
                              ? 'Loading order details…'
                              : 'Total ${formatShillings(s.amount)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (s != null) _StatusPill(status: s.status),
                  if (s != null)
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      color: Colors.grey.shade600,
                    ),
                ],
              ),
            ),
          ),
          if (s != null && open) ...[
            const Divider(height: 1),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.32,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                itemCount: s.items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) =>
                    _ItemRow(item: s.items[index]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
              child: Column(
                children: [
                  if (s.deliveryFee > 0) ...[
                    _TotalRow('Items', formatShillings(s.itemsTotal)),
                    _TotalRow('Delivery', formatShillings(s.deliveryFee)),
                  ],
                  _TotalRow('Order total', formatShillings(s.amount),
                      bold: true),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});

  final OrderChatSummaryItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48,
            height: 48,
            child: item.image.isEmpty
                ? Container(
                    color: Colors.grey.shade100,
                    child: Icon(Icons.image_outlined,
                        color: Colors.grey.shade400),
                  )
                : CachedNetworkImage(
                    imageUrl: item.image,
                    fit: BoxFit.cover,
                    placeholder: (_, __) =>
                        Container(color: Colors.grey.shade100),
                    errorWidget: (_, __, ___) => Container(
                      color: Colors.grey.shade100,
                      child: Icon(Icons.broken_image_outlined,
                          color: Colors.grey.shade400),
                    ),
                  ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (item.variant.isNotEmpty)
                Text(
                  item.variant,
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
              Text(
                '${item.qty} × ${formatShillings(item.unitPrice)}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          formatShillings(item.lineTotal),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color: bold ? sellerBlack : Colors.grey.shade700,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final (String, OrderChatTone) status;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = status;
    final color = switch (tone) {
      OrderChatTone.waiting => const Color(0xffa96a00),
      OrderChatTone.active => sellerGreen,
      OrderChatTone.done => const Color(0xff1c8a55),
      OrderChatTone.problem => const Color(0xffc93a3a),
    };
    return Container(
      constraints: const BoxConstraints(maxWidth: 140),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _QuickReplies extends StatelessWidget {
  const _QuickReplies({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        itemCount: kSellerQuickReplies.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, index) => ActionChip(
          label: Text(kSellerQuickReplies[index]),
          labelStyle: const TextStyle(fontSize: 12.5, color: sellerGreen),
          backgroundColor: Colors.white,
          side: BorderSide(color: sellerGreen.withValues(alpha: 0.3)),
          visualDensity: VisualDensity.compact,
          onPressed: () => onPick(kSellerQuickReplies[index]),
        ),
      ),
    );
  }
}

class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.date});

  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final d = date ?? DateTime.now();
    final now = DateTime.now();
    final yesterday = now.subtract(const Duration(days: 1));
    final label = _sameDay(d, now)
        ? 'Today'
        : _sameDay(d, yesterday)
            ? 'Yesterday'
            : DateFormat('d MMM yyyy').format(d);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: Colors.black54),
          ),
        ),
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({
    required this.message,
    required this.isMine,
    required this.firstOfGroup,
    required this.lastOfGroup,
  });

  final ChatMessage message;
  final bool isMine;
  final bool firstOfGroup;
  final bool lastOfGroup;

  @override
  Widget build(BuildContext context) {
    final bubbleColor = isMine ? sellerGreen : Colors.white;
    final textColor = isMine ? Colors.white : sellerBlack;
    const r = Radius.circular(16);
    const tight = Radius.circular(4);
    final radius = BorderRadius.only(
      topLeft: !isMine && !firstOfGroup ? tight : r,
      bottomLeft: !isMine && !lastOfGroup ? tight : r,
      topRight: isMine && !firstOfGroup ? tight : r,
      bottomRight: isMine && !lastOfGroup ? tight : r,
    );
    final text = message.displayText.trim();

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.76,
        ),
        margin: EdgeInsets.only(bottom: lastOfGroup ? 10 : 3),
        padding: message.isImage
            ? const EdgeInsets.all(4)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: radius,
          border: isMine ? null : Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMine &&
                firstOfGroup &&
                !message.isImage &&
                message.senderDisplayName.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  message.senderDisplayName,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: sellerGreen,
                  ),
                ),
              ),
            if (message.isImage)
              GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _PhotoViewer(url: message.imageUrl),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: CachedNetworkImage(
                    imageUrl: message.imageUrl,
                    width: 220,
                    height: 220,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(
                      width: 220,
                      height: 220,
                      color: Colors.grey.shade200,
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator(strokeWidth: 2),
                    ),
                    errorWidget: (_, __, ___) => Container(
                      width: 220,
                      height: 120,
                      color: Colors.grey.shade200,
                      alignment: Alignment.center,
                      child: const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
              ),
            if (text.isNotEmpty)
              Padding(
                padding: message.isImage
                    ? const EdgeInsets.fromLTRB(8, 6, 8, 0)
                    : EdgeInsets.zero,
                child: Text(
                  text,
                  style: TextStyle(color: textColor, height: 1.35),
                ),
              ),
            Padding(
              padding: message.isImage
                  ? const EdgeInsets.fromLTRB(8, 3, 8, 4)
                  : const EdgeInsets.only(top: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatTime(message.createdAt),
                    style: TextStyle(
                      fontSize: 10,
                      color: isMine
                          ? Colors.white.withValues(alpha: 0.82)
                          : Colors.grey.shade500,
                    ),
                  ),
                  if (isMine) ...[
                    const SizedBox(width: 3),
                    Icon(
                      message.createdAt == null
                          ? Icons.schedule
                          : Icons.done,
                      size: 12,
                      color: Colors.white.withValues(alpha: 0.82),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime? dateTime) {
    if (dateTime == null) {
      return 'Sending…';
    }
    final hour = dateTime.hour.toString().padLeft(2, '0');
    final minute = dateTime.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.contain,
            placeholder: (_, __) =>
                const CircularProgressIndicator(color: Colors.white),
            errorWidget: (_, __, ___) =>
                const Icon(Icons.broken_image_outlined, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
